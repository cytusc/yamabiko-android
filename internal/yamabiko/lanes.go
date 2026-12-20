// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package yamabiko

import (
	"fmt"
	"net/netip"
	"sort"
	"strings"

	"github.com/AFK-in-RL/tsubasa/conf"
	"github.com/AFK-in-RL/yamabiko/internal/names"
)

// Lanes: the config's [lanes] names choices of exit, each set to a node, and
// a rule of route.rules that names one in place of "proxy" sends what it
// rules through the tunnel by that node:
//
//	[lanes]
//	work = "backup"
//
//	[route]
//	rules = ["suffix,example.org,work", "cidr,203.0.113.0/24,work"]
//
// Which lane a name goes by is decided where every other rule about names is,
// at the DNS question (internal/names): the question itself goes by the
// lane's exit, and the addresses it is answered with are the lane's. Which
// client has a lane's connections is liveClient's.

// lanesTable is the config table of the lanes: lanes.<name> = "<node>".
const lanesTable = "lanes."

// lanesFromDoc reads [lanes]: lane -> the node it is set to.
func lanesFromDoc(d *conf.Doc) (map[string]string, error) {
	var out map[string]string
	for _, key := range d.Keys() {
		raw, ok := strings.CutPrefix(key, lanesTable)
		if !ok {
			continue
		}
		name, err := names.LaneName(raw)
		if err != nil {
			return nil, fmt.Errorf("[lanes]: %v", err)
		}
		exit := strings.TrimSpace(d.Str(key, ""))
		if exit == "" {
			return nil, fmt.Errorf("[lanes]: lane %q is set to no node", name)
		}
		if _, dup := out[name]; dup {
			return nil, fmt.Errorf("[lanes]: lane %q is there twice", name)
		}
		if out == nil {
			out = map[string]string{}
		}
		out[name] = exit
	}
	return out, nil
}

// laneNames lists the lanes, in order.
func laneNames(lanes map[string]string) []string {
	out := make([]string, 0, len(lanes))
	for name := range lanes {
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}

// validateLanes checks [lanes] as far as a config alone can say: the names,
// and that the mode is one lanes work in. A lane set to a node the config
// does not have is not refused here: a subscription may drop a node, and the
// lane is then closed, and says so, while the rest of the tunnel runs.
func validateLanes(d *conf.Doc) (map[string]string, error) {
	lanes, err := lanesFromDoc(d)
	if err != nil || len(lanes) == 0 {
		return nil, err
	}
	if strings.TrimSpace(d.Str("socks-listen", "")) != "" {
		return nil, fmt.Errorf("[lanes] needs the network adapter (tun-addr), not socks-listen")
	}
	if len(d.Strs("nodes")) == 0 {
		return nil, fmt.Errorf("[lanes] sets each lane to a node: list the exits in nodes, as tsubasa:// links")
	}
	return lanes, nil
}

// setLaneInConfig records the node a lane is set to, for the next run. The
// caller holds the config lock.
func setLaneInConfig(cfgPath, lane, node string) error {
	d, err := conf.ParseFile(cfgPath)
	if err != nil {
		return err
	}
	f := fieldsFromDoc(d)
	if _, ok := f.Lanes[lane]; !ok {
		return fmt.Errorf("the config has no lane %q", lane)
	}
	f.Lanes[lane] = node
	toml := composeTOML(f, d.Str("password", ""))
	d2, err := conf.Parse([]byte(toml))
	if err == nil {
		err = validateYamabikoDoc(d2)
	}
	if err != nil {
		return fmt.Errorf("composed config invalid: %w", err)
	}
	return conf.WriteFileAtomic(cfgPath, []byte(toml), 0o600)
}

// laneNet is an address rule that names a lane.
type laneNet struct {
	net  netip.Prefix
	lane string
}

// splitLaneRules parts the rules about addresses into those that name a lane,
// those that say block (dropped at the adapter before anything else sees
// them), and the rest, which are the per-application engine's.
func splitLaneRules(addrRules []string, lanes map[string]string) (nets []laneNet, blocks []netip.Prefix, rest []string, err error) {
	for _, line := range addrRules {
		parts := strings.SplitN(line, ",", 3)
		if len(parts) == 3 {
			target := strings.ToLower(strings.TrimSpace(parts[2]))
			_, isLane := lanes[target]
			isBlock := target == "block" || target == "reject"
			if isLane || isBlock {
				switch strings.ToLower(strings.TrimSpace(parts[0])) {
				case "cidr", "ip-cidr", "ip":
				default:
					if isLane {
						return nil, nil, nil, fmt.Errorf("route rule %q has invalid type %q", line, strings.TrimSpace(parts[0]))
					}
					// A rule of another kind that says block is left for the
					// engine to refuse, naming what it does not know.
					rest = append(rest, line)
					continue
				}
				pfx, perr := netip.ParsePrefix(strings.TrimSpace(parts[1]))
				if perr != nil || !pfx.Addr().Is4() {
					return nil, nil, nil, fmt.Errorf("route rule %q has invalid IPv4 CIDR %q", line, strings.TrimSpace(parts[1]))
				}
				if isLane {
					nets = append(nets, laneNet{pfx.Masked(), target})
				} else {
					blocks = append(blocks, pfx.Masked())
				}
				continue
			}
		}
		rest = append(rest, line)
	}
	// The narrowest first: the first that holds an address is the one that
	// names it most closely.
	sort.SliceStable(nets, func(i, j int) bool { return nets[i].net.Bits() > nets[j].net.Bits() })
	return nets, blocks, rest, nil
}

// laneOfNets is the lane the address rules give addr, "" for none.
func laneOfNets(nets []laneNet, addr netip.Addr) string {
	for _, n := range nets {
		if n.net.Contains(addr) {
			return n.lane
		}
	}
	return ""
}

// laneRouting is which lane a packet, or a destination, goes by: the lane of
// its name where the names desk knows one, or else of an address rule.
type laneRouting struct {
	desk   *names.Desk // nil: names are not read (names.enabled = false)
	nets   []laneNet
	blocks []netip.Prefix // address rules that say block
}

func (r *laneRouting) ofPacket(pkt []byte) string {
	if r.desk != nil {
		if lane := r.desk.Lane(pkt); lane != "" {
			return lane
		}
	}
	if len(r.nets) == 0 || len(pkt) < 20 || pkt[0]>>4 != 4 {
		return ""
	}
	return laneOfNets(r.nets, netip.AddrFrom4([4]byte(pkt[16:20])))
}

func (r *laneRouting) ofAddr(addr netip.Addr) string {
	if r.desk != nil {
		if lane := r.desk.LaneOf(addr); lane != "" {
			return lane
		}
	}
	return laneOfNets(r.nets, addr)
}

// blockedAddr reports whether an address rule says block for addr.
func (r *laneRouting) blockedAddr(addr netip.Addr) bool {
	for _, p := range r.blocks {
		if p.Contains(addr) {
			return true
		}
	}
	return false
}

// blockedPacket reports whether an address rule says block for the packet's
// destination.
func (r *laneRouting) blockedPacket(pkt []byte) bool {
	return len(r.blocks) > 0 && len(pkt) >= 20 && pkt[0]>>4 == 4 &&
		r.blockedAddr(netip.AddrFrom4([4]byte(pkt[16:20])))
}

// blockRouter drops what an address rule says block, before the direct
// router can send it out and before the tunnel can carry it. It sits after
// the names desk, so a blocked name still gets its NXDOMAIN answer.
type blockRouter struct {
	routing *laneRouting
}

func (b *blockRouter) RouteOutbound(pkt []byte) bool { return !b.routing.blockedPacket(pkt) }
func (b *blockRouter) RouteInbound([]byte) bool      { return true }

// laneRoutingOf reads a config's lanes and the address rules that name them.
func laneRoutingOf(d *conf.Doc, desk *names.Desk) (lanes map[string]string, routing *laneRouting, err error) {
	if lanes, err = lanesFromDoc(d); err != nil {
		return nil, nil, err
	}
	addrRules, _ := splitRules(d.Strs("route.rules"))
	nets, blocks, _, err := splitLaneRules(addrRules, lanes)
	if err != nil {
		return nil, nil, err
	}
	return lanes, &laneRouting{desk: desk, nets: nets, blocks: blocks}, nil
}
