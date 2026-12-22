package journal

import (
	"bytes"
	"encoding/binary"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestEncodeSimple(t *testing.T) {
	got := string(Encode(PriInfo, "fake-edr", "hello", map[string]string{"FAKE_EDR_REGISTERED": "false", "A_FIELD": "x"}))
	want := "MESSAGE=hello\nPRIORITY=6\nSYSLOG_IDENTIFIER=fake-edr\nA_FIELD=x\nFAKE_EDR_REGISTERED=false\n"
	if got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestEncodeMultiline(t *testing.T) {
	got := Encode(PriInfo, "id", "two\nlines", nil)
	var want bytes.Buffer
	want.WriteString("MESSAGE\n")
	var n [8]byte
	binary.LittleEndian.PutUint64(n[:], 9)
	want.Write(n[:])
	want.WriteString("two\nlines\nPRIORITY=6\nSYSLOG_IDENTIFIER=id\n")
	if !bytes.Equal(got, want.Bytes()) {
		t.Errorf("got %q, want %q", got, want.Bytes())
	}
}

func TestSendToSocket(t *testing.T) {
	dir, err := os.MkdirTemp("", "j") // short path: socket names are limited to 108 bytes
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = os.RemoveAll(dir) }()
	sock := filepath.Join(dir, "s")
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: sock, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = conn.Close() }()
	var fallback bytes.Buffer
	w := &Writer{Identifier: "fake-edr", Socket: sock, Fallback: &fallback}
	if err := w.Send(PriWarning, "msg", map[string]string{"FAKE_EDR_EVENT": "test"}); err != nil {
		t.Fatal(err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	buf := make([]byte, 4096)
	n, err := conn.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	if got := string(buf[:n]); !strings.Contains(got, "FAKE_EDR_EVENT=test\n") || !strings.Contains(got, "PRIORITY=4\n") {
		t.Errorf("datagram = %q", got)
	}
	if fallback.Len() != 0 {
		t.Errorf("fallback used although the socket exists: %q", fallback.String())
	}
}

func TestFallbackWithoutJournal(t *testing.T) {
	var fallback bytes.Buffer
	w := &Writer{Identifier: "fake-edr", Socket: filepath.Join(t.TempDir(), "none"), Fallback: &fallback}
	if err := w.Send(PriInfo, "hello", map[string]string{"FAKE_EDR_REGISTERED": "false"}); err != nil {
		t.Fatal(err)
	}
	if got := fallback.String(); got != "<6>fake-edr: hello FAKE_EDR_REGISTERED=false\n" {
		t.Errorf("fallback = %q", got)
	}
}

func TestRejectsBadFieldNames(t *testing.T) {
	w := &Writer{Identifier: "x", Socket: "/nonexistent", Fallback: &bytes.Buffer{}}
	for _, name := range []string{"", "_PID", "lower", "1ST", "HAS-DASH"} {
		if err := w.Send(PriInfo, "m", map[string]string{name: "v"}); err == nil {
			t.Errorf("accepted field name %q", name)
		}
	}
}
