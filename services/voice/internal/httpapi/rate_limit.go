package httpapi

import (
	"net/http"
	"strconv"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
)

// 首轮阈值（58 号施工设计 W3）：语音回合按观察会话计数。
const (
	voiceTurnLimit = 10
	voiceTurnSpan  = time.Minute
)

// allowTurnCreate 判断语音回合是否允许创建；超限时写好 429 与 Retry-After。
// 语音是可选能力：被限流时文字路径不受影响。
func (a *API) allowTurnCreate(w http.ResponseWriter, r *http.Request, sessionID string) bool {
	ok, retry := a.limiter.Allow("voice.turn", sessionID, voiceTurnLimit, voiceTurnSpan)
	if ok {
		return true
	}
	seconds := int(retry.Seconds() + 0.999)
	if seconds < 1 {
		seconds = 1
	}
	w.Header().Set("Retry-After", strconv.Itoa(seconds))
	httpx.WriteError(w, r, http.StatusTooManyRequests, "too_many_requests",
		"语音使用太频繁，请稍后再试；可以继续用文字。")
	return false
}
