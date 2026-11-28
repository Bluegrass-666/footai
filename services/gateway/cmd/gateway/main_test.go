package main

import (
	"encoding/json"
	"strings"
	"testing"
)

// 共享显示的白名单投影也要带上部署能力，否则用户端无法区分“能力关闭”与“共享显示静音”。
func TestSharedSessionViewCarriesVoiceCapability(t *testing.T) {
	raw, err := json.Marshal(sharedSessionView{
		SessionID:       "s-1",
		DisplayMode:     "shared",
		VoiceCapability: "local",
	})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"voice_capability":"local"`) {
		t.Fatalf("共享投影缺少 voice_capability: %s", raw)
	}
}

// 共享投影也要带上防剧透档位：它是本场控制设置，不是私人资料；
// 不带会让客户端回落到 strict，投屏时显示错误档位。
func TestSharedSessionViewCarriesSpoilerMode(t *testing.T) {
	raw, err := json.Marshal(sharedSessionView{
		SessionID:   "s-1",
		DisplayMode: "shared",
		SpoilerMode: "fast",
	})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"spoiler_mode":"fast"`) {
		t.Fatalf("共享投影缺少 spoiler_mode: %s", raw)
	}
}
