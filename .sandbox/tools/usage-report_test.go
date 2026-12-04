// Run tests / テスト実行:
//   go test -v ./usage-report.go ./usage-report_test.go
//
// File-specific invocation is required because multiple package main
// files coexist in this directory.
// 同ディレクトリに複数の package main ファイルがあるため、ファイル指定が必要。

package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func newTestReport() *Report {
	return &Report{
		Models: make(map[string]*ModelStats),
		Daily:  make(map[string]map[string]*ModelStats),
		Grand:  &ModelStats{},
	}
}

// usageLine builds one assistant JSONL line. An empty id omits message.id.
// usageLine は assistant の JSONL 1行を作る。id が空なら message.id を省く。
func usageLine(id string, output int, text string) string {
	idField := ""
	if id != "" {
		idField = fmt.Sprintf(`"id":%q,`, id)
	}
	return fmt.Sprintf(`{"type":"assistant","sessionId":"s1","timestamp":"2026-01-01T12:00:00Z",`+
		`"message":{%s"role":"assistant","model":"claude-test","content":%q,`+
		`"usage":{"input_tokens":10,"output_tokens":%d,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000}}}`,
		idField, text, output)
}

// scanLines writes each group of lines to its own file and scans them all into one report.
// scanLines は行のグループごとにファイルを作り、すべてを1つの Report に集計する。
func scanLines(t *testing.T, files ...[]string) *Report {
	t.Helper()
	dir := t.TempDir()
	report := newTestReport()
	sessions := make(map[string]bool)
	for i, lines := range files {
		path := filepath.Join(dir, fmt.Sprintf("%d.jsonl", i))
		if err := os.WriteFile(path, []byte(strings.Join(lines, "\n")+"\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		scanFile(path, time.Time{}, time.Time{}, "", report, sessions)
	}
	return report
}

// TestScanFileCountsEachResponseOnce verifies the totals when one API response
// spans several lines.
// TestScanFileCountsEachResponseOnce は、1つのAPI応答が複数行に分かれる場合の集計を検証する。
func TestScanFileCountsEachResponseOnce(t *testing.T) {
	tests := []struct {
		name     string
		files    [][]string
		messages int
		output   int64
	}{
		{"repeated usage / 同じ使用量の繰り返し",
			[][]string{{usageLine("a", 50, ""), usageLine("a", 50, ""), usageLine("a", 50, "")}}, 1, 50},
		{"growing output / 出力が増えていく",
			[][]string{{usageLine("a", 1, ""), usageLine("a", 1, ""), usageLine("a", 50, "")}}, 1, 50},
		{"smaller value last / 最後の値が小さい",
			[][]string{{usageLine("a", 50, ""), usageLine("a", 1, "")}}, 1, 50},
		{"different responses / 別々の応答",
			[][]string{{usageLine("a", 50, ""), usageLine("b", 7, ""), usageLine("a", 50, "")}}, 2, 57},
		{"same response in two files / 2ファイルに同じ応答",
			[][]string{{usageLine("a", 50, "")}, {usageLine("a", 50, "")}}, 1, 50},
		{"no id counts every line / IDなしは全行を数える",
			[][]string{{usageLine("", 50, ""), usageLine("", 50, "")}}, 2, 100},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			r := scanLines(t, tt.files...)
			n := int64(tt.messages)
			want := ModelStats{
				InputTokens:              10 * n,
				OutputTokens:             tt.output,
				CacheCreationInputTokens: 100 * n,
				CacheReadInputTokens:     1000 * n,
				Messages:                 tt.messages,
			}
			if r.Messages != tt.messages {
				t.Errorf("report.Messages = %d, want %d", r.Messages, tt.messages)
			}
			if *r.Grand != want {
				t.Errorf("Grand = %+v, want %+v", *r.Grand, want)
			}
			if got := r.Models["claude-test"]; got == nil || *got != want {
				t.Errorf("Models = %+v, want %+v", got, want)
			}
			daily := ModelStats{}
			for _, models := range r.Daily {
				for _, s := range models {
					daily.merge(s)
				}
			}
			if daily != want {
				t.Errorf("Daily total = %+v, want %+v", daily, want)
			}
		})
	}
}

// TestScanFileLargeLine verifies that a line over 10MB and the lines after it are counted.
// TestScanFileLargeLine は、10MB超の行とその後続行も集計されることを検証する。
func TestScanFileLargeLine(t *testing.T) {
	r := scanLines(t, []string{
		usageLine("a", 1, ""),
		usageLine("b", 2, strings.Repeat("x", 11*1024*1024)),
		usageLine("c", 4, ""),
	})
	if r.Messages != 3 || r.Grand.OutputTokens != 7 {
		t.Errorf("got %d messages, %d output tokens; want 3, 7", r.Messages, r.Grand.OutputTokens)
	}
}
