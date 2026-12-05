package main

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/companion/internal/commentary"
	"example.com/football-companion/services/companion/internal/llm"
)

// 回放解说入口。
//
// 合同（openspec: replay-commentary）：只接受公开事实与支持侧；模型失败或超时时
// 用确定性文案继续播报，不沉默。这个端点不面向终端用户，由 director 调用。

type commentaryResponse struct {
	Text   string `json:"text"`
	Source string `json:"source"`
}

func handleCommentary(gen commentary.Generator, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var facts commentary.Facts
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8<<10))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&facts); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求体不合法")
			return
		}
		if facts.Slot == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少事件类型")
			return
		}

		angle := commentary.Angle(facts.EventKey)
		if facts.Slot == "replay_start" {
			angle = commentary.OpeningAngle(facts.EventKey)
		}
		if gen != nil {
			if text, err := gen.Generate(r.Context(), facts, angle); err == nil && text != "" {
				httpx.WriteJSON(w, http.StatusOK, commentaryResponse{Text: text, Source: "model"})
				return
			}
		}
		text := commentary.Fallback(facts, angle)
		if text == "" {
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "解说暂时不可用")
			return
		}
		logger.Info("解说降级", "match_id", facts.MatchID, "slot", facts.Slot)
		httpx.WriteJSON(w, http.StatusOK, commentaryResponse{Text: text, Source: "fallback"})
	}
}

// newCommentaryGenerator 在 live 模式下用真模型；其它模式一律走确定性降级。
func newCommentaryGenerator(completer llm.Completer, mode llm.Mode) commentary.Generator {
	client, ok := completer.(*llm.Client)
	if !ok || mode != llm.ModeLive {
		return nil
	}
	return commentary.ModelGenerator{
		Call: func(ctx context.Context, system, user string, temperature float64) (string, error) {
			return client.CompleteChat(ctx, system, user, temperature)
		},
	}
}
