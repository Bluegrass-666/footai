package ttsclient

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSynthesizeMapsConflictCodes(t *testing.T) {
	cases := []struct {
		code string
		want error
	}{
		{"voice_in_use", ErrVoiceInUse},
		{"speech_too_long", ErrTooLong},
		{"speech_not_eligible", ErrNotEligible},
	}
	for _, c := range cases {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(http.StatusConflict)
			_, _ = io.WriteString(w, `{"code":"`+c.code+`"}`)
		}))
		cli := New(srv.URL)
		_, err := cli.Synthesize(context.Background(), Request{})
		srv.Close()
		if !errors.Is(err, c.want) {
			t.Fatalf("%s 应映射为 %v，得到 %v", c.code, c.want, err)
		}
	}
}
