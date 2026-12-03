// replay-stream 是合成事实流回放驱动。
//
// 读取脚本 → 按比赛分钟推进 → 逐批提交候选给账本。
// 只产出候选：确认、冲突、更正与投影全部沿用既有账本规则。
// 不发起网络请求，不直接写确认条目或比分。
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/services/facts/internal/replay"
	"example.com/football-companion/services/facts/internal/store"
)

func main() {
	scriptPath := flag.String("script", "", "回放脚本 JSON 路径")
	speed := flag.Float64("speed", 0, "倍速覆盖（比赛分钟/秒，默认 1）；0 表示使用脚本值")
	dryRun := flag.Bool("dry-run", false, "只校验并打印计划，不写库")
	flag.Parse()

	if *scriptPath == "" {
		fmt.Fprintln(os.Stderr, "需要 -script <path>")
		os.Exit(2)
	}

	raw, err := os.ReadFile(*scriptPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "读取脚本失败: %v\n", err)
		os.Exit(2)
	}

	script, ops, err := replay.Parse(raw)
	if err != nil {
		fmt.Fprintf(os.Stderr, "脚本校验失败: %v\n", err)
		os.Exit(2)
	}
	if *speed > 0 {
		script.Speed = *speed
	}
	batches := replay.Batches(ops)

	if *dryRun {
		for _, batch := range batches {
			for _, op := range batch {
				fmt.Printf("minute=%d slot=%s action=%s op=%s\n",
					op.AtMinute, op.Slot, op.Action, op.OperationID)
			}
		}
		fmt.Printf("dry-run: %d 批 / %d 条操作，未写库\n", len(batches), len(ops))
		return
	}

	cfg, err := config.Load("facts")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}
	openCtx, cancelOpen := context.WithTimeout(context.Background(), 15*time.Second)
	st, err := store.Open(openCtx, cfg.PostgresDSN)
	cancelOpen()
	if err != nil {
		fmt.Fprintf(os.Stderr, "数据库连接失败: %v\n", err)
		os.Exit(1)
	}
	defer st.Close()

	started := time.Now()
	for i, batch := range batches {
		if err := waitUntil(started, batch[0].AtMinute, script.Speed); err != nil {
			fmt.Fprintf(os.Stderr, "节奏错误: %v\n", err)
			os.Exit(2)
		}
		cf := &store.CandidateFile{
			SourceID:      script.SourceID,
			SourceVersion: script.SourceVersion,
		}
		for _, op := range batch {
			cf.Operations = append(cf.Operations, store.CandidateOperation{
				OperationID:     op.OperationID,
				MatchExternalID: script.MatchExternalID,
				Slot:            op.Slot,
				Action:          op.Action,
				TargetEventKey:  op.TargetKey,
				Payload:         op.Payload,
			})
		}
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		res, err := st.ApplyCandidates(ctx, cf, false, false)
		cancel()
		if err != nil {
			fmt.Fprintf(os.Stderr, "第 %d 批（minute=%d）应用失败: %v\n", i+1, batch[0].AtMinute, err)
			os.Exit(1)
		}
		out, _ := json.Marshal(res)
		fmt.Printf("minute=%d applied: %s\n", batch[0].AtMinute, out)
	}
	fmt.Printf("回放完成: %d 批 / %d 条操作\n", len(batches), len(ops))
}

// waitUntil 按 1 比赛分钟 = 1 秒（speed=1）推进；speed 越大越快。
func waitUntil(started time.Time, minute int, speed float64) error {
	if speed <= 0 {
		speed = replay.DefaultSpeed
	}
	target := time.Duration(float64(minute) / speed * float64(time.Second))
	if wait := target - time.Since(started); wait > 0 {
		time.Sleep(wait)
	}
	return nil
}
