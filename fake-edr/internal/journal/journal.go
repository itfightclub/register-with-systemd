// Package journal sends structured entries to systemd-journald using its
// native protocol: one datagram per entry on /run/systemd/journal/socket.
// Without a journal (no systemd), entries go to stderr as one line each.
package journal

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"os"
	"sort"
	"strings"
)

// DefaultSocket is journald's native socket.
const DefaultSocket = "/run/systemd/journal/socket"

// Priorities, as in syslog.
const (
	PriErr     = 3
	PriWarning = 4
	PriInfo    = 6
	PriDebug   = 7
)

// Writer sends entries for one program.
type Writer struct {
	Identifier string
	Socket     string
	Fallback   io.Writer
}

// New returns a Writer that uses journald, or stderr when there is none.
func New(identifier string) *Writer {
	return &Writer{Identifier: identifier, Socket: DefaultSocket, Fallback: os.Stderr}
}

// Send writes one entry. Field names must be upper case letters, digits and
// underscores, and must not start with an underscore.
func (w *Writer) Send(priority int, message string, fields map[string]string) error {
	for k := range fields {
		if !validName(k) {
			return fmt.Errorf("invalid journal field name %q", k)
		}
	}
	conn, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: w.Socket, Net: "unixgram"})
	if err != nil {
		return w.fallback(priority, message, fields)
	}
	defer func() { _ = conn.Close() }()
	_, err = conn.Write(Encode(priority, w.Identifier, message, fields))
	return err
}

// Encode builds one native-protocol datagram. Values with a newline use the
// binary form: name, newline, little-endian 64-bit length, value, newline.
func Encode(priority int, identifier, message string, fields map[string]string) []byte {
	var b bytes.Buffer
	put := func(k, v string) {
		if !strings.Contains(v, "\n") {
			b.WriteString(k + "=" + v + "\n")
			return
		}
		b.WriteString(k + "\n")
		var n [8]byte
		binary.LittleEndian.PutUint64(n[:], uint64(len(v)))
		b.Write(n[:])
		b.WriteString(v + "\n")
	}
	put("MESSAGE", message)
	put("PRIORITY", fmt.Sprint(priority))
	put("SYSLOG_IDENTIFIER", identifier)
	for _, k := range sortedKeys(fields) {
		put(k, fields[k])
	}
	return b.Bytes()
}

func (w *Writer) fallback(priority int, message string, fields map[string]string) error {
	if w.Fallback == nil {
		return nil
	}
	parts := []string{fmt.Sprintf("<%d>%s: %s", priority, w.Identifier, message)}
	for _, k := range sortedKeys(fields) {
		parts = append(parts, k+"="+fields[k])
	}
	_, err := fmt.Fprintln(w.Fallback, strings.Join(parts, " "))
	return err
}

func sortedKeys(m map[string]string) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func validName(k string) bool {
	if k == "" || k[0] == '_' || (k[0] >= '0' && k[0] <= '9') {
		return false
	}
	for _, c := range k {
		upper, digit := c >= 'A' && c <= 'Z', c >= '0' && c <= '9'
		if !upper && !digit && c != '_' {
			return false
		}
	}
	return true
}
