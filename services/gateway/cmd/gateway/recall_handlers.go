// CP4b：召回上下文入口。
//
// 只回答"本回合可以提起哪几条已保存的内容"，不生成任何文字。
// 保存不等于可用：暂停、已删除、已到期、有撤回屏障的对象都不出现；
// 删除处理期间整体关闭，不返回"其余还能用"的对象。
package main

import (
	"log/slog"
	"net/http"
	"sort"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/recall"
	"example.com/football-companion/services/gateway/internal/store"
)

type recallItemJSON struct {
	Kind            string `json:"kind"`
	Value           any    `json:"value,omitempty"`
	Purpose         string `json:"purpose"`
	RecalledBecause string `json:"recalled_because"`
	ExpiresAt       string `json:"expires_at"`
	NeedsReview     bool   `json:"needs_review"`
}

func registerRecallRoutes(mux *http.ServeMux, st *store.Store, logger *slog.Logger) {
	mux.HandleFunc("GET /v1/recall-context", handleRecallContext(st, logger))
}

func handleRecallContext(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		sessionID := strings.TrimSpace(r.Header.Get(headerSession))
		if sessionID == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "session_required",
				"需要本场会话标识才能查看可用的已保存内容")
			return
		}
		v, err := st.GetViewer(r.Context(), sessionID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		// 共享显示：服务端直接拒绝，不依赖前端隐藏。
		if v.DisplayMode == "shared" || v.VisibilityProfile == "shared" {
			httpx.WriteError(w, r, http.StatusForbidden, "MEMORY_SCOPE_DENIED",
				"此设备暂不能查看私人资料")
			return
		}
		if v.SessionState == "deleted" {
			httpx.WriteError(w, r, http.StatusGone, "session_deleted",
				"本场数据已删除，不会再被引用")
			return
		}

		// 删除处理期间：整体关闭召回，不返回任何对象。
		if busy, err := st.DeletionInProgress(r.Context(), sessionID); err != nil {
			logger.Error("删除状态查询失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法确认删除状态，前不引用已保存内容")
			return
		} else if busy {
			httpx.WriteError(w, r, http.StatusConflict, "DELETE_IN_PROGRESS",
				"正在删除，期间不引用任何已保存内容")
			return
		}

		// 会话已结束：不再产生任何召回驱动的表达。
		if v.SessionState != "active" && v.SessionState != "paused" {
			writeRecall(w, nil, store.RecallVersion(nil, 0, ""))
			return
		}
		// 访客没有持久资料：空结果，不引导建立身份。
		if v.SubjectKind != "verified" {
			writeRecall(w, nil, store.RecallVersion(nil, 0, ""))
			return
		}

		task := recall.ValidTask(r.URL.Query().Get("task"))
		objects, err := st.RecallObjects(r.Context(), v.SubjectID)
		if err != nil {
			logger.Error("召回对象查询失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法读取可用的已保存内容，请稍后再试")
			return
		}
		// 许可仍生效才谈得上召回：撤回了许可，对象即使还在也不得被提起。
		granted, err := st.GrantedScopes(r.Context(), v.SubjectID)
		if err != nil {
			logger.Error("许可查询失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法确认这项许可，请稍后再试")
			return
		}
		barriers, err := st.RecallBarrierCount(r.Context(), v.SubjectID)
		if err != nil {
			logger.Error("撤回屏障计数失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法读取可用的已保存内容，请稍后再试")
			return
		}

		// 指定单个对象时给出明确原因：能被关掉的东西要能被解释清楚。
		if scope := strings.TrimSpace(r.URL.Query().Get("scope")); scope != "" {
			for _, o := range objects {
				if o.Kind != scope {
					continue
				}
				if !o.Active || o.Tombstoned {
					httpx.WriteError(w, r, http.StatusConflict, "MEMORY_PAUSED",
						"这项已经关掉了；需要时可以重新打开")
					return
				}
			}
		}

		in := make([]recall.Object, 0, len(objects))
		for _, o := range objects {
			in = append(in, recall.Object{
				Kind:       o.Kind,
				Value:      o.Value,
				Purpose:    o.Purpose,
				Active:     o.Active,
				Consented:  consented(o.Kind, granted),
				ExpiresAt:  o.ExpiresAt,
				Tombstoned: o.Tombstoned,
				Version:    o.Version,
			})
		}
		writeRecall(w, recall.Build(in, task, time.Now()),
			store.RecallVersion(objects, barriers, consentSignature(granted)))
	}
}

// consentSignature 把生效中的许可类别压成稳定字符串（排序后拼接），
// 让召回版本能反映"对象没动但资格变了"。
func consentSignature(granted map[string]bool) string {
	kinds := make([]string, 0, len(granted))
	for k, ok := range granted {
		if ok {
			kinds = append(kinds, k)
		}
	}
	sort.Strings(kinds)
	return strings.Join(kinds, ",")
}

// consented 判断某个对象类别是否仍有生效许可。//
// 共同记录没有对应的许可卡类型（CP4a 只建了表达与观赛两类），
// 它的可见性由"本人主体 + 私有可见性"承担，这里按已许可处理。
func consented(kind string, granted map[string]bool) bool {
	if kind == recall.KindSharedRecord {
		return true
	}
	return granted[kind]
}

func writeRecall(w http.ResponseWriter, items []recall.Item, version string) {
	out := make([]recallItemJSON, 0, len(items))
	for _, it := range items {
		row := recallItemJSON{
			Kind:            it.Kind,
			Purpose:         it.Purpose,
			RecalledBecause: it.RecalledBecause,
			NeedsReview:     it.NeedsReview,
		}
		if len(it.Value) > 0 {
			row.Value = it.Value
		}
		if it.ExpiresAt != nil {
			row.ExpiresAt = it.ExpiresAt.UTC().Format(time.RFC3339)
		}
		out = append(out, row)
	}
	httpx.WriteJSON(w, http.StatusOK, map[string]any{
		"items":          out,
		"recall_version": version,
	})
}
