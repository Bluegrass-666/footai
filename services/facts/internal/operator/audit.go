package operator

import (
	"net/http"
	"strconv"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
)

// handleAudit 查询某场次的最小责任线索。
func (s *Service) handleAudit(w http.ResponseWriter, r *http.Request) {
	matchID := strings.TrimSpace(r.URL.Query().Get("match_id"))
	if matchID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少 match_id")
		return
	}
	if _, ok := s.authorizeAny(w, r, []Role{RoleMatchLead, RolePublishReviewer}, RoleMatchLead,
		matchID, "audit.read", "match", matchID); !ok {
		return
	}

	from, ok := parseTimeParam(w, r, "from")
	if !ok {
		return
	}
	to, ok := parseTimeParam(w, r, "to")
	if !ok {
		return
	}
	limit := 100
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 500 {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "limit 必须在 1 到 500 之间")
			return
		}
		limit = n
	}

	items, err := s.st.ListAudit(r.Context(), matchID,
		strings.TrimSpace(r.URL.Query().Get("object_id")), from, to, limit)
	if err != nil {
		s.logger.Error("查询审计失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "审计暂时不可用")
		return
	}
	httpx.WriteJSON(w, http.StatusOK, map[string]any{"items": items, "count": len(items)})
}

func parseTimeParam(w http.ResponseWriter, r *http.Request, name string) (*time.Time, bool) {
	raw := strings.TrimSpace(r.URL.Query().Get(name))
	if raw == "" {
		return nil, true
	}
	t, err := time.Parse(time.RFC3339, raw)
	if err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", name+" 必须是 RFC3339 时间")
		return nil, false
	}
	return &t, true
}
