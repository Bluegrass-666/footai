package main

import (
	"net/http"
	"strconv"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/packages/gokit/ratelimit"
)

// 首轮阈值（58 号施工设计 W3）。改值需要新的决策记录，不得静默调整。
const (
	sessionCreateLimit     = 120
	sessionCreateWindow    = time.Minute
	identityIssuanceLimit  = 10
	identityIssuanceWindow = time.Hour
	recoveryIssuanceLimit  = 10
	recoveryIssuanceWindow = time.Hour
	observationLimit       = 30
	observationWindow      = time.Minute
)

// actionLimiter 是进程内计数；重启清零，多实例各算一份（已知边界）。
var actionLimiter = ratelimit.New()

// allowAction 判断动作是否允许；超限时写好 429 与 Retry-After。
// 只有昂贵动作调用它；结束、静音、控制、环境与删除的路径里没有这次调用。
func allowAction(w http.ResponseWriter, r *http.Request, action, key string, limit int, span time.Duration) bool {
	ok, retry := actionLimiter.Allow(action, key, limit, span)
	if ok {
		return true
	}
	seconds := int(retry.Seconds() + 0.999)
	if seconds < 1 {
		seconds = 1
	}
	w.Header().Set("Retry-After", strconv.Itoa(seconds))
	httpx.WriteError(w, r, http.StatusTooManyRequests, "too_many_requests",
		"操作太频繁，请稍后再试；本场仍可继续，也可以结束。")
	return false
}
