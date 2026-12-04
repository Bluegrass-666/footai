package llm

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func labelServer(t *testing.T, label string) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Fatalf("请求体不是 JSON: %v", err)
		}
		if body["response_format"] == nil {
			t.Fatal("标签请求应要求 JSON 输出")
		}
		content, _ := json.Marshal(map[string]string{"label": label})
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []map[string]any{{"message": map[string]string{"content": string(content)}}},
		})
	}))
}

func TestLabelAcceptsEnum(t *testing.T) {
	srv := labelServer(t, "comfort")
	defer srv.Close()
	c := NewClient(srv.URL, "", "test-model")
	got, err := c.Label(context.Background(), "对面开始追分了", "home")
	if err != nil || got != "comfort" {
		t.Fatalf("期望 comfort，得到 %q err=%v", got, err)
	}
}

func TestLabelRejectsUnknown(t *testing.T) {
	srv := labelServer(t, "angry")
	defer srv.Close()
	c := NewClient(srv.URL, "", "test-model")
	if _, err := c.Label(context.Background(), "随便", "home"); err == nil {
		t.Fatal("枚举外的标签应报错")
	}
}

func TestLabelTimesOut(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(1200 * time.Millisecond)
	}))
	defer srv.Close()
	c := NewClient(srv.URL, "", "test-model")
	start := time.Now()
	if _, err := c.Label(context.Background(), "好配合", "home"); err == nil {
		t.Fatal("超时应报错")
	}
	if elapsed := time.Since(start); elapsed > 1000*time.Millisecond {
		t.Fatalf("标签调用应约 800ms 超时，实际 %v", elapsed)
	}
}
