// Package buildinfo 提供构建期注入的版本信息。
//
// 默认值用于本地开发；发布构建通过 -ldflags 覆盖：
//
//	go build -ldflags "-X example.com/football-companion/packages/gokit/buildinfo.Version=1.2.3 \
//	  -X example.com/football-companion/packages/gokit/buildinfo.Commit=$(git rev-parse --short HEAD) \
//	  -X example.com/football-companion/packages/gokit/buildinfo.BuiltAt=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
package buildinfo

var (
	// Version 是服务版本，默认开发版本号。
	Version = "0.1.0-dev"

	// Commit 是构建对应的提交标识。
	Commit = "unknown"

	// BuiltAt 是构建时间，RFC3339 格式。
	BuiltAt = "unknown"

	// ContractVersion 是服务实现所依据的契约版本，须与 packages/contracts 保持一致。
	ContractVersion = "2.21.0"
)
