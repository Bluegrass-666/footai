// refresh 是 I2 的静态赛程刷新入口：读取 fixture → 校验 → 写入。
//
// 只支持合成来源 demo-fixture 与 S1 静态赛程；不发起任何网络请求。
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/services/facts/internal/ingest"
	"example.com/football-companion/services/facts/internal/store"
)

func main() {
	var (
		source         = flag.String("source", "fixture", "来源标识：只支持 fixture")
		fixturePath    = flag.String("fixture", "", "fixture JSON 路径")
		dryRun         = flag.Bool("dry-run", false, "只校验并输出将发生的变更，不写库")
		simulateFails  = flag.Int("simulate-failure", 0, "记录 N 次抓取失败，用于健康演练")
		licenseExpired = flag.Bool("license-expired", false, "把来源标记为许可过期并停止消费")
	)
	flag.Parse()

	if *source != "fixture" {
		fmt.Fprintf(os.Stderr, "只支持 -source fixture，收到 %q\n", *source)
		os.Exit(2)
	}
	if !*licenseExpired && *simulateFails <= 0 && *fixturePath == "" {
		fmt.Fprintln(os.Stderr, "需要 -fixture <path>，或使用 -simulate-failure / -license-expired")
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

	if *licenseExpired {
		if err := st.SetSourceStopped(ctx, "demo-fixture", "expired"); err != nil {
			fmt.Fprintf(os.Stderr, "标记许可过期失败: %v\n", err)
			os.Exit(1)
		}
		fmt.Println(`{"source":"demo-fixture","state":"stopped","reason":"license_expired"}`)
		return
	}
	if *simulateFails > 0 {
		state, failures := "", 0
		for i := 0; i < *simulateFails; i++ {
			state, failures, err = st.RecordSourceFailure(ctx, "demo-fixture")
			if err != nil {
				fmt.Fprintf(os.Stderr, "记录失败状态失败: %v\n", err)
				os.Exit(1)
			}
		}
		fmt.Printf("{\"source\":\"demo-fixture\",\"state\":%q,\"consecutive_failures\":%d}\n", state, failures)
		return
	}

	fx, err := ingest.Load(*fixturePath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "fixture 校验失败: %v\n", err)
		os.Exit(2)
	}
	if fx.SourceID != "demo-fixture" {
		fmt.Fprintf(os.Stderr, "fixture source_id 必须是 demo-fixture，收到 %q\n", fx.SourceID)
		os.Exit(2)
	}

	res, err := st.ApplyFixture(ctx, fx, *dryRun)
	if err != nil {
		fmt.Fprintf(os.Stderr, "刷新失败: %v\n", err)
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
