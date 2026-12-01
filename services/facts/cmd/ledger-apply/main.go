// ledger-apply 是 F2 的候选输入入口：读取 fixture → 校验 → 追加 → 投影。
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/services/facts/internal/store"
)

func main() {
	var (
		fixturePath = flag.String("fixture", "", "候选 fixture JSON 路径")
		dryRun      = flag.Bool("dry-run", false, "只校验并投影，不写库")
	)
	flag.Parse()
	if *fixturePath == "" {
		fmt.Fprintln(os.Stderr, "需要 -fixture <path>")
		os.Exit(2)
	}
	raw, err := os.ReadFile(*fixturePath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "读取 fixture 失败: %v\n", err)
		os.Exit(2)
	}
	var fx store.CandidateFile
	if err := json.Unmarshal(raw, &fx); err != nil {
		fmt.Fprintf(os.Stderr, "解析 fixture 失败: %v\n", err)
		os.Exit(2)
	}
	if fx.SourceID == "" || fx.SourceVersion == "" || len(fx.Operations) == 0 {
		fmt.Fprintln(os.Stderr, "fixture 需要 source_id、source_version 与 operations")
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

	operatorMode := strings.TrimSpace(os.Getenv("OPERATOR_ROSTER_FILE")) != ""
	res, err := st.ApplyCandidates(ctx, &fx, *dryRun, operatorMode)
	if err != nil {
		fmt.Fprintf(os.Stderr, "应用候选失败: %v\n", err)
		os.Exit(1)
	}
	out := map[string]any{
		"source":         fx.SourceID,
		"source_version": fx.SourceVersion,
		"dry_run":        *dryRun,
		"result":         res,
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	_ = enc.Encode(out)
}
