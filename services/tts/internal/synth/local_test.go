package synth

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestLocalSynthesize(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/synthesize" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Type", "audio/wav")
		w.Header().Set("X-Duration-Ms", "2400")
		_, _ = w.Write(WrapPCM(make([]byte, 480), 2400))
	}))
	defer srv.Close()

	l, err := NewLocal(srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	data, dur, err := l.Synthesize(context.Background(), "这句会被合成", 15000)
	if err != nil {
		t.Fatal(err)
	}
	if dur != 2400 {
		t.Fatalf("时长应取引擎返回的 2400，得到 %d", dur)
	}
	if len(data) == 0 || string(data[0:4]) != "RIFF" {
		t.Fatal("应返回 WAV 字节")
	}
}

func TestLocalTimeout(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(200 * time.Millisecond)
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	l, _ := NewLocal(srv.URL)
	l.hc.Timeout = 30 * time.Millisecond
	if _, _, err := l.Synthesize(context.Background(), "慢引擎", 15000); !errors.Is(err, ErrEngineTimeout) {
		t.Fatalf("应返回超时，得到 %v", err)
	}
}

func TestLocalServerError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer srv.Close()

	l, _ := NewLocal(srv.URL)
	if _, _, err := l.Synthesize(context.Background(), "失败引擎", 15000); !errors.Is(err, ErrEngineFailed) {
		t.Fatalf("应映射为引擎失败，得到 %v", err)
	}
}

func TestLocalEngineDown(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
	url := srv.URL
	srv.Close()

	l, _ := NewLocal(url)
	if _, _, err := l.Synthesize(context.Background(), "引擎已停", 15000); !errors.Is(err, ErrEngineFailed) {
		t.Fatalf("引擎不可达应映射为失败，得到 %v", err)
	}
	if err := l.Healthy(context.Background()); !errors.Is(err, ErrEngineFailed) {
		t.Fatalf("健康探测应失败，得到 %v", err)
	}
}
