package httpapi

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"example.com/football-companion/services/companion/internal/store"
	"example.com/football-companion/services/companion/internal/ttsclient"
	"example.com/football-companion/services/companion/internal/turn"
)

// captureTTS 记下送进合成的原文，用来断言"多媒介只吃定稿"。
type captureTTS struct {
	segments []string
	last     ttsclient.Request
}

func (c *captureTTS) Synthesize(_ context.Context, req ttsclient.Request) (*ttsclient.Result, error) {
	c.last = req
	c.segments = append(c.segments, req.Text)
	return &ttsclient.Result{SpeechID: "sp-1", Mode: "stub"}, nil
}

// CP4c：声音与字幕必须来自同一份定稿文本，合成不得改写。
//
// 一句话可能被拆成多段合成，但拼起来必须与正文逐字相同——不扩写、不改语气。
func TestSpeechInputMatchesPresentedText(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	cap := &captureTTS{}
	s.cfg.TTS = cap
	// 让本场允许声音，present 才会请求合成。
	s.cfg.Store.(*fakeStore).turns["ct-s"] = &store.Turn{
		TurnID: "ct-s", SessionID: "s-1", State: string(turn.StateReceived),
		PresentationPolicy: "voice_optional", ControlVersion: 7, OpenedAt: time.Now(),
	}
	const text = "这场目前一比零，主队领先。"
	s.present(context.Background(), s.cfg.Store.(*fakeStore).turns["ct-s"], "fact_answer", text)

	if len(cap.segments) == 0 {
		t.Fatalf("未请求合成，无法验证多媒介一致")
	}
	if got := strings.Join(cap.segments, ""); got != text {
		t.Fatalf("合成输入与正文不一致：合成=%q 正文=%q", got, text)
	}
}
