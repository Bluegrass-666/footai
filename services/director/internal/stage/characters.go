package stage

// Character 是可切换的舞台角色。
//
// 合同（openspec: stage-character）：
//   - 清单由服务端下发，客户端不得硬编码；
//   - 角色只在本场生效，不写用户资料或跨场偏好；
//   - 资源缺失时由客户端回退默认角色，不影响文字与声音。
type Character struct {
	ID       string `json:"character_id"`
	Name     string `json:"name"`
	Resource string `json:"resource"`
	// Ready 为 false 的角色仍在目录中占位，但不下发、也不接受写入：
	// 资源尚未进仓时不把用户引到一张空画面上。
	Ready bool `json:"-"`
}

// DefaultCharacterID 是新会话的默认角色。
const DefaultCharacterID = "lixiaozhi"

// BackupCharacterID 是资源加载失败时的备用角色：体积最小、贴图 768，
// 在新模型加载不出来时仍能给出一个可渲染的画面。
const BackupCharacterID = "rabbit"

// CharacterCatalog 是角色目录，随二进制发布；新增角色只需加资源目录与一条目录项。
//
// 荔小枝为用户原创 Live2D 资产（Cubism 5 导出），已进仓并核对文件名；
// 黑小松尚未制作，保留占位但不下发。新增角色时把 Ready 改为 true，
// 并确认 Resource 与 web/live2d/ 下的实际文件名一致。
var CharacterCatalog = []Character{
	{ID: "lixiaozhi", Name: "荔小枝", Resource: "lixiaozhi/cheer3_final_16.model3.json", Ready: true},
	{ID: "rabbit", Name: "兔子", Resource: "rabbit/rabbit_768_16step.model3.json", Ready: true},
	{ID: "heixiaosong", Name: "黑小松", Resource: "heixiaosong/heixiaosong.model3.json", Ready: false},
}

// Characters 返回当前对外下发的角色清单（只含资源已就绪的角色）。
//
// 返回值是副本：调用方改动不会污染目录。
func Characters() []Character {
	out := make([]Character, 0, len(CharacterCatalog))
	for _, c := range CharacterCatalog {
		if c.Ready {
			out = append(out, c)
		}
	}
	return out
}

// LookupCharacter 按 id 查找目录项；不在目录中返回 nil。
func LookupCharacter(id string) *Character {
	for i := range CharacterCatalog {
		if CharacterCatalog[i].ID == id {
			c := CharacterCatalog[i]
			return &c
		}
	}
	return nil
}

// SelectableCharacter 报告 id 是否在对外清单内（存在且资源就绪）。
func SelectableCharacter(id string) (*Character, bool) {
	c := LookupCharacter(id)
	if c == nil || !c.Ready {
		return nil, false
	}
	return c, true
}
