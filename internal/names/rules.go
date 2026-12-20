// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package names

import (
	"bufio"
	"crypto/sha256"
	"fmt"
	"hash"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

// Verdict is what a rule says of a name.
type Verdict uint8

const (
	None   Verdict = iota // no rule names it
	Direct                // resolved outside the tunnel, and reached outside it
	Proxy                 // resolved and reached through the tunnel
	Block                 // does not exist
)

func (v Verdict) String() string {
	switch v {
	case Direct:
		return "direct"
	case Proxy:
		return "proxy"
	case Block:
		return "block"
	}
	return ""
}

// ParseVerdict reads a rule's last field.
func ParseVerdict(s string) (Verdict, bool) {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "direct":
		return Direct, true
	case "proxy":
		return Proxy, true
	case "block", "reject":
		return Block, true
	}
	return None, false
}

// Rule is one line that decided a name, kept to say so afterwards.
type Rule struct {
	Verdict Verdict
	Text    string // the rule as written, or the list and the entry in it
	// Lane is the lane a name ruled into the tunnel goes by, when the rule
	// names one ("suffix,example.com,work"): the exit that lane is set to
	// carries it. Empty, the name goes by the exit in use.
	Lane string
}

// Rules decides names. The most specific rule wins, whatever order they were
// written in: a rule for the name itself, then the rule for the longest suffix
// of it, then the first keyword it contains, then the first regex that matches
// it. Between a rule written out and an entry of a list for the same name, the
// rule written out wins.
type Rules struct {
	lanes    map[string]bool // the lanes a rule may name
	exact    map[string]*Rule
	suffix   map[string]*Rule
	keywords []keywordRule
	regexes  []regexRule
	explicit map[string]bool // exact and suffix keys set by a rule written out
	count    int
	direct   int       // how many of them say direct
	sum      hash.Hash // of every rule added and every list entry read, in order
}

type keywordRule struct {
	word string
	rule *Rule
}

type regexRule struct {
	re   *regexp.Regexp
	rule *Rule
}

// NewRules returns an empty set: no name has a verdict. lanes are the lanes
// its rules may name in place of a verdict.
func NewRules(lanes ...string) *Rules {
	r := &Rules{lanes: map[string]bool{}, exact: map[string]*Rule{}, suffix: map[string]*Rule{}, explicit: map[string]bool{}, sum: sha256.New()}
	for _, l := range lanes {
		r.lanes[strings.ToLower(strings.TrimSpace(l))] = true
	}
	return r
}

// LaneName reads the name of a lane as a config writes it: lower-cased, made
// of letters, digits, '-' and '_', and none of the words a rule's last field
// already means.
func LaneName(s string) (string, error) {
	name := strings.ToLower(strings.TrimSpace(s))
	if name == "" || len(name) > 32 {
		return "", fmt.Errorf("a lane's name is 1 to 32 characters, got %q", s)
	}
	for _, c := range []byte(name) {
		if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-' || c == '_') {
			return "", fmt.Errorf("a lane's name is made of letters, digits, '-' and '_', got %q", s)
		}
	}
	switch name {
	case "direct", "proxy", "block", "reject", "smart":
		return "", fmt.Errorf("%q is what a rule already says, and cannot name a lane", name)
	}
	return name, nil
}

// way reads a rule's last field: a verdict, or one of the lanes, which is the
// tunnel by that lane's exit.
func (r *Rules) way(s string) (Verdict, string, error) {
	if v, ok := ParseVerdict(s); ok {
		return v, "", nil
	}
	lane := strings.ToLower(strings.TrimSpace(s))
	if r.lanes[lane] {
		return Proxy, lane, nil
	}
	if len(r.lanes) == 0 {
		return None, "", fmt.Errorf("a name is direct, proxy or block, not %q", strings.TrimSpace(s))
	}
	return None, "", fmt.Errorf("a name is direct, proxy, block or a lane of [lanes], not %q", strings.TrimSpace(s))
}

// Len is how many names, suffixes and keywords have a rule.
func (r *Rules) Len() int {
	if r == nil {
		return 0
	}
	return r.count
}

// cleanName lower-cases a name and strips the dots and wildcard marks lists
// write around one ("*.example.com", "+.example.com", ".example.com").
func cleanName(s string) string {
	s = strings.ToLower(strings.TrimSpace(s))
	s = strings.TrimPrefix(s, "*")
	s = strings.TrimPrefix(s, "+")
	return strings.Trim(s, ".")
}

func validName(s string) bool {
	if s == "" || len(s) > maxNameLen {
		return false
	}
	for _, label := range strings.Split(s, ".") {
		if label == "" || len(label) > 63 {
			return false
		}
		for _, c := range []byte(label) {
			if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-' || c == '_') {
				return false
			}
		}
	}
	return true
}

// IsNameRule reports whether a line of route.rules, given its type field, is a
// rule about names (as against one about addresses).
func IsNameRule(kind string) bool {
	switch strings.ToLower(strings.TrimSpace(kind)) {
	case "domain", "full", "suffix", "domain-suffix", "keyword", "domain-keyword",
		"regex", "domain-regex", "regexp", "list":
		return true
	}
	return false
}

// Add reads one rule, "kind,value,verdict":
//
//	domain,www.example.com,direct    the name itself
//	suffix,example.com,proxy         the name and everything under it
//	keyword,tracker,block            any name with the word in it
//	regex,^ad[0-9]+\.example,block   any name the expression matches
//	list,china.txt,direct            every name in a file, each as a suffix
//	suffix,example.org,work          through the tunnel, by the lane "work"
//
// A list's path is taken from dir when it is not absolute.
func (r *Rules) Add(line, dir string) error {
	parts := strings.SplitN(line, ",", 3)
	if len(parts) != 3 {
		return fmt.Errorf("rule %q must be kind,value,verdict", line)
	}
	kind := strings.ToLower(strings.TrimSpace(parts[0]))
	value := strings.TrimSpace(parts[1])
	verdict, lane, err := r.way(parts[2])
	if err != nil {
		return fmt.Errorf("rule %q: %v", line, err)
	}
	says := verdict.String()
	if lane != "" {
		says = lane
	}
	text := kind + "," + value + "," + says
	fmt.Fprintf(r.sum, "%s\n", text)
	switch kind {
	case "domain", "full":
		name := cleanName(value)
		if !validName(name) {
			return fmt.Errorf("rule %q: %q is not a domain name", line, value)
		}
		r.set(r.exact, "="+name, name, &Rule{verdict, text, lane}, true)
	case "suffix", "domain-suffix":
		name := cleanName(value)
		if !validName(name) {
			return fmt.Errorf("rule %q: %q is not a domain name", line, value)
		}
		r.set(r.suffix, "."+name, name, &Rule{verdict, text, lane}, true)
	case "keyword", "domain-keyword":
		word := strings.ToLower(value)
		if word == "" || strings.ContainsAny(word, " \t") {
			return fmt.Errorf("rule %q: a keyword is a run of characters without spaces", line)
		}
		r.keywords = append(r.keywords, keywordRule{word, &Rule{verdict, text, lane}})
		r.count++
		if verdict == Direct {
			r.direct++
		}
	case "regex", "domain-regex", "regexp":
		if value == "" {
			return fmt.Errorf("rule %q: a regex is a pattern to match a name with", line)
		}
		// The name matched is lower-cased; (?i) makes a pattern written in
		// either case match it the way the writer expected.
		re, err := regexp.Compile("(?i)" + value)
		if err != nil {
			return fmt.Errorf("rule %q: %v", line, err)
		}
		r.regexes = append(r.regexes, regexRule{re, &Rule{verdict, text, lane}})
		r.count++
		if verdict == Direct {
			r.direct++
		}
	case "list":
		path := value
		if !filepath.IsAbs(path) {
			path = filepath.Join(dir, path)
		}
		entries, err := ReadList(path)
		if err != nil {
			return fmt.Errorf("rule %q: %w", line, err)
		}
		for _, name := range entries {
			fmt.Fprintf(r.sum, "\t%s\n", name)
			r.set(r.suffix, "."+name, name, &Rule{verdict, "list," + value + "," + says + " (" + name + ")", lane}, false)
		}
	default:
		return fmt.Errorf("rule %q has no such kind %q", line, parts[0])
	}
	return nil
}

// Same reports whether r and o are the same rules, read the same way: the
// same lines in the same order, and lists of the same names.
func (r *Rules) Same(o *Rules) bool {
	if r == nil || o == nil {
		return r == o
	}
	return string(r.sum.Sum(nil)) == string(o.sum.Sum(nil))
}

// CheckRule says whether a rule can be read, without reading any list it
// names. lanes are the lanes it may name.
func CheckRule(line string, lanes ...string) error {
	r := NewRules(lanes...)
	parts := strings.SplitN(line, ",", 3)
	if len(parts) == 3 && strings.EqualFold(strings.TrimSpace(parts[0]), "list") {
		if _, _, err := r.way(parts[2]); err != nil {
			return fmt.Errorf("rule %q: %v", line, err)
		}
		if strings.TrimSpace(parts[1]) == "" {
			return fmt.Errorf("rule %q names no list", line)
		}
		return nil
	}
	return r.Add(line, "")
}

func (r *Rules) set(m map[string]*Rule, key, name string, rule *Rule, explicit bool) {
	old, there := m[name]
	if !there {
		r.count++
	} else if !explicit && r.explicit[key] {
		return // a list does not overrule a rule written out
	}
	if there && old.Verdict == Direct {
		r.direct--
	}
	if rule.Verdict == Direct {
		r.direct++
	}
	m[name] = rule
	if explicit {
		r.explicit[key] = true
	}
}

// Match returns the verdict on name and the rule that gave it, or None.
func (r *Rules) Match(name string) (Verdict, *Rule) {
	if r == nil || r.count == 0 {
		return None, nil
	}
	name = strings.Trim(strings.ToLower(name), ".")
	if rule := r.exact[name]; rule != nil {
		return rule.Verdict, rule
	}
	for rest := name; rest != ""; {
		if rule := r.suffix[rest]; rule != nil {
			return rule.Verdict, rule
		}
		i := strings.IndexByte(rest, '.')
		if i < 0 {
			break
		}
		rest = rest[i+1:]
	}
	for _, k := range r.keywords {
		if strings.Contains(name, k.word) {
			return k.rule.Verdict, k.rule
		}
	}
	for _, x := range r.regexes {
		if x.re.MatchString(name) {
			return x.rule.Verdict, x.rule
		}
	}
	return None, nil
}

// maxListEntries bounds one list file.
const maxListEntries = 1 << 20

// ReadList reads a file of domain names, one to a line, in any of the forms
// such lists are published in:
//
//	example.com          .example.com        *.example.com      +.example.com
//	DOMAIN-SUFFIX,example.com               DOMAIN,example.com
//	server=/example.com/114.114.114.114     (a dnsmasq configuration)
//	  - '+.example.com'                     (a YAML list)
//
// Blank lines, comments (#, //, ;) and a "payload:" heading are skipped. A line
// that is none of these fails the whole file: a list half read would send the
// names it lost the wrong way without a word.
func ReadList(path string) ([]string, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var out []string
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 64<<10), 1<<20)
	for n := 1; sc.Scan(); n++ {
		line := strings.TrimSpace(strings.TrimPrefix(sc.Text(), "\xef\xbb\xbf"))
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") || strings.HasPrefix(line, ";") || line == "payload:" {
			continue
		}
		name, ok := listEntry(line)
		if !ok {
			return nil, fmt.Errorf("%s line %d: %q is not a domain name in any form a list is written in", path, n, line)
		}
		if len(out) >= maxListEntries {
			return nil, fmt.Errorf("%s holds more than %d names", path, maxListEntries)
		}
		out = append(out, name)
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("%s names no domain", path)
	}
	return out, nil
}

func listEntry(line string) (string, bool) {
	if i := strings.Index(line, " #"); i >= 0 { // a comment after the entry
		line = strings.TrimSpace(line[:i])
	}
	line = strings.TrimSpace(strings.TrimPrefix(line, "- ")) // a YAML list item
	line = strings.Trim(line, `'"`)
	if rest, ok := strings.CutPrefix(line, "server=/"); ok { // dnsmasq
		name, _, found := strings.Cut(rest, "/")
		if !found {
			return "", false
		}
		line = name
	} else if kind, rest, found := strings.Cut(line, ","); found {
		switch strings.ToUpper(strings.TrimSpace(kind)) {
		case "DOMAIN-SUFFIX", "DOMAIN":
			line, _, _ = strings.Cut(rest, ",") // a policy may follow the name
		default:
			return "", false
		}
	}
	name := cleanName(line)
	return name, validName(name)
}
