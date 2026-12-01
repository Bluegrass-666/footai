package stage

import (
	"encoding/json"
	"os"
	"time"
)

// LedgerAsset 是台账里的一条资产（52 §2.2）。
type LedgerAsset struct {
	AssetID            string `json:"asset_id"`
	AssetKind          string `json:"asset_kind"`
	RightsBasis        string `json:"rights_basis"`
	ExpiryOrReviewDate string `json:"expiry_or_review_date"`
	FallbackAsset      string `json:"fallback_asset"`
	WithdrawalAction   string `json:"withdrawal_action"`
	// WithdrawnAt 非空表示该资产已下架；下架后不得再被目录引用。
	WithdrawnAt *string `json:"withdrawn_at"`
}

type ledgerFile struct {
	Assets []LedgerAsset `json:"assets"`
}

// Ledger 是资产台账的只读视图。
type Ledger struct {
	assets map[string]LedgerAsset
}

// LoadLedger 读取台账文件。文件缺失时返回空台账（所有资产都不可用，属失败关闭）。
func LoadLedger(path string) (*Ledger, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return &Ledger{assets: map[string]LedgerAsset{}}, nil
		}
		return nil, err
	}
	var f ledgerFile
	if err := json.Unmarshal(raw, &f); err != nil {
		return nil, err
	}
	m := make(map[string]LedgerAsset, len(f.Assets))
	for _, a := range f.Assets {
		m[a.AssetID] = a
	}
	return &Ledger{assets: m}, nil
}

// Available 返回此刻可用（未过期、未下架）的资产集合。
func (l *Ledger) Available(now time.Time) map[string]bool {
	out := make(map[string]bool, len(l.assets))
	for id, a := range l.assets {
		if a.WithdrawnAt != nil && *a.WithdrawnAt != "" {
			continue
		}
		if a.ExpiryOrReviewDate != "" {
			exp, err := time.Parse("2006-01-02", a.ExpiryOrReviewDate)
			if err != nil || !now.Before(exp.Add(24*time.Hour)) {
				continue
			}
		}
		out[id] = true
	}
	return out
}

// Known 判断资产是否在台账里（无论是否可用）。
func (l *Ledger) Known(assetID string) bool {
	_, ok := l.assets[assetID]
	return ok
}
