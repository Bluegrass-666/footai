import os
import tempfile
import unittest

from embedding_cache import EmbeddingCache, voice_key


class EmbeddingCacheTest(unittest.TestCase):
    def setUp(self):
        fd, self.path = tempfile.mkstemp(suffix=".wav")
        os.write(fd, b"0123456789")
        os.close(fd)
        self.cache = EmbeddingCache()

    def tearDown(self):
        os.unlink(self.path)

    def test_hit_skips_build(self):
        key = voice_key(self.path)
        self.cache.get_or_build(key, lambda: "emb")
        self.cache.get_or_build(key, lambda: "again")
        self.assertEqual(self.cache.builds, 1, "同一指纹只应构建一次")
        self.assertEqual(len(self.cache), 1)

    def test_file_change_rebuilds(self):
        key1 = voice_key(self.path)
        self.cache.get_or_build(key1, lambda: "emb1")
        with open(self.path, "wb") as f:
            f.write(b"0123456789abc")
        key2 = voice_key(self.path)
        self.assertNotEqual(key1, key2, "文件变了，指纹必须变")
        self.cache.get_or_build(key2, lambda: "emb2")
        self.assertEqual(self.cache.builds, 2)


if __name__ == "__main__":
    unittest.main()
