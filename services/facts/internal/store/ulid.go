package store

import (
	"crypto/rand"
	"time"
)

const crockford = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

// newULID 生成 26 位 Crockford Base32 的 ULID：
// 48 位毫秒时间 + 80 位随机；首字符 0–7。
func newULID() (string, error) {
	var b [16]byte
	ms := uint64(time.Now().UnixMilli())
	b[0] = byte(ms >> 40)
	b[1] = byte(ms >> 32)
	b[2] = byte(ms >> 24)
	b[3] = byte(ms >> 16)
	b[4] = byte(ms >> 8)
	b[5] = byte(ms)
	if _, err := rand.Read(b[6:]); err != nil {
		return "", err
	}
	e := func(i byte) byte { return crockford[i&0x1F] }
	out := [26]byte{
		e(b[0] >> 5),
		e(b[0]),
		e(b[1] >> 3),
		e((b[1] << 2) | (b[2] >> 6)),
		e(b[2] >> 1),
		e((b[2] << 4) | (b[3] >> 4)),
		e((b[3] << 1) | (b[4] >> 7)),
		e(b[4] >> 2),
		e((b[4] << 3) | (b[5] >> 5)),
		e(b[5]),
		e(b[6] >> 3),
		e((b[6] << 2) | (b[7] >> 6)),
		e(b[7] >> 1),
		e((b[7] << 4) | (b[8] >> 4)),
		e((b[8] << 1) | (b[9] >> 7)),
		e(b[9] >> 2),
		e((b[9] << 3) | (b[10] >> 5)),
		e(b[10]),
		e(b[11] >> 3),
		e((b[11] << 2) | (b[12] >> 6)),
		e(b[12] >> 1),
		e((b[12] << 4) | (b[13] >> 4)),
		e((b[13] << 1) | (b[14] >> 7)),
		e(b[14] >> 2),
		e((b[14] << 3) | (b[15] >> 5)),
		e(b[15]),
	}
	return string(out[:]), nil
}
