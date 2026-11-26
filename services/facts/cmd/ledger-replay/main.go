// ledger-replay 是 F4 的回放入口：从 position 0 重放账本，可选写成新快照。
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/services/facts/internal/store"
)

func main() {
	var (
		match = flag.String("match", "", "场次内部 ID 或外部 ID")
		upTo  = flag.Int64("position", 0, "只回放该位置及之前的条目；0 表示全部")
		write = flag.Bool("write", false, "把回放结果写成新快照版本")
	)

	flag.Parse()
	if *match == "" {
		fmt.Fprintln(os.Stderr, "需要 -match <match_id|external_id>")
		os.Exit(2)
	}

	cfg, err := config.Load("facts")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	st, err := store.Open(ctx, cfg.PostgresDSN)
	if err != nil {
		fmt.Fprintf(os.Stderr, "数据库连接失败: %v\n", err)
		os.Exit(1)
	}
	defer st.Close()

	matchID, err := st.ResolveMatchID(ctx, *match)
	if err != nil {
		fmt.Fprintf(os.Stderr, "未知场次: %v\n", err)
		os.Exit(2)
	}

	snap, err := st.Replay(ctx, matchID, *upTo)
	if err != nil {
		fmt.Fprintf(os.Stderr, "回放失败: %v\n", err)
		os.Exit(1)
	}
	if *write {
		version, err := st.NextVersion(ctx, matchID)
		if err != nil {
			fmt.Fprintf(os.Stderr, "读取版本失败: %v\n", err)
			os.Exit(1)
		}
		snap.Version = version
		if err := st.WriteSnapshot(ctx, snap); err != nil {
			fmt.Fprintf(os.Stderr, "写入快照失败: %v\n", err)
			os.Exit(1)
		}
	}

	out := map[string]any{
		"match_id":        snap.MatchID,
		"state":           snap.State,
		"completeness":    snap.Completeness,
		"note":            snap.Note,
		"score_home":      snap.ScoreHome,
		"score_away":      snap.ScoreAway,
		"ledger_position": snap.LedgerPos,
		"version":         snap.Version,
		"written":         *write,
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	_ = enc.Encode(out)
}
