"""音色嵌入缓存：按参考音文件指纹做键，只驻内存。

约束（CP3b 设计 §4）：同一参考音第二次起不得重算；文件被替换必须自动重建。
"""
import os
from dataclasses import dataclass
from typing import Any, Callable, Dict, Optional


@dataclass(frozen=True)
class VoiceKey:
    path: str
    size: int
    mtime_ns: int


def voice_key(path: str) -> VoiceKey:
    st = os.stat(path)
    return VoiceKey(path=os.path.abspath(path), size=st.st_size, mtime_ns=st.st_mtime_ns)


class EmbeddingCache:
    """极小的嵌入缓存。引擎重启即丢失，属于设计允许的失效。"""

    def __init__(self) -> None:
        self._items: Dict[VoiceKey, Any] = {}
        self._builds = 0

    def get(self, key: VoiceKey) -> Optional[Any]:
        return self._items.get(key)

    def get_or_build(self, key: VoiceKey, build: Callable[[], Any]) -> Any:
        hit = self._items.get(key)
        if hit is not None:
            return hit
        value = build()
        self._items[key] = value
        self._builds += 1
        return value

    @property
    def builds(self) -> int:
        """实际构建次数，测试与健康端点用。"""
        return self._builds

    def __len__(self) -> int:
        return len(self._items)
