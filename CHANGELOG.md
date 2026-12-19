# Changelog

Versions follow [semantic versioning](https://semver.org). What yamabiko and
the server it connects to need in common is not a release number but the
tsubasa **wire protocol version** they settle on in the handshake;
`yamabiko -version` prints both.

## 1.0.0-rc.3 — 2026-12-19

Built against tsubasa 1.0.0-rc.3: a session no longer opens with
datagrams of one length, and keepalives and calibration keep no fixed beat
(see tsubasa's changelog). A node reached over UDP or fake-TCP without
obfuscation is warned about when yamabiko starts or moves to it. Wire protocol
1, as before: a server of an earlier build still works, but TCP goes to it as
packets, not as streams, until it is of this build too, and yamabiko's log
says so (tsubasa's changelog, under *Changed*). From the same changes: with
`fec.enabled` a path that has lost nothing for long is sent repairs only
where they cost little, one to a hundred packets of a full stream and none
of a thin one (`fec.min` is 0 by default; a configuration that names it
keeps what it names); a
one-way stream is not taken for a dead path; and when the machine's network
changes yamabiko has its new session in a second or two, not after five of
silence.

### New

- **The line's upload speed, told to it** (`max-rate = "30M"`, or *Upload at
  most* in the panel's settings). What yamabiko sends as streams then never
  goes above it on the wire, IP and UDP headers counted; below it the rate
  is found as before. Downloads are the exit's: tsubasa-tun's `-max-rate`.
  Unset, nothing changes.

- **A node behind a chain of relays, with the session still its own**
  (`via=` in a node's link). A link may name a chain of relays
  (`tsubasa-middle`) in place of the server:
  `tsubasa://own-password@relay.example:15300?via=chain-password#Home`. Its
  address is the chain's first relay and `via` the chain's password; the
  session is with the server at the chain's end (an exit of this build, its
  `-carry-listen`), under the node's own password, which no relay has. The
  relays carry bytes they cannot read, the exit knows yamabiko by its own
  password, and TCP goes as streams end to end, where through relays alone
  it goes as packets; each hop repairs its own loss and has its own look.
  The adapter's MTU is 1343 where a node has `via` and `tun-mtu` is not set,
  at the default `mtu`; less with a smaller one.
  The panel keeps such a node's `via` and has no field for it: add the node
  as a link. tsubasa's changelog has what was measured, in an emulated
  chain and over a real one.
- **The flows that lose least, found each way.** Where an exit listens on a
  range of ports (`tsubasa-tun -listen :15300-15307`, an exit of this build),
  yamabiko keeps one flow more than it uses to a port drawn from the range,
  on trial, and each end moves its traffic to a flow that proves clearly
  better for its own direction: routers choose a flow's way by its ports,
  and choose again for the way back. Nothing is set in yamabiko; `paths`
  is then the most flows that carry traffic each way. What is found belongs
  to the session, so a hop or a reconnection looks again. tsubasa's changelog
  has what was measured.
- **`hop = "10m"`: a new session from fresh ports every so often.** At
  intervals drawn around the one given, yamabiko leaves its session to an
  exit for a new one made from new source ports, with a handshake of its own,
  the new one serving before the old is let go; connections under way go on
  across it. The panel's settings have the field. With an exit of this build
  nothing is lost at a hop, in the adapter's packets as in the streams: the
  exit keeps the old session until it hears yamabiko on the new one, and
  yamabiko tells it which session the new one takes the place of. An exit
  older than this loses, in adapter mode, what is sent in the two round trips
  a session takes to make. tsubasa's changelog has what was measured.
- **The QUIC look.** `look = "quic"` with `look-name`, in the obfuscation's
  place and over UDP: a session opens as a browser's HTTP/3 handshake to the
  named site and every packet after has the form of a QUIC packet. It needs a
  server of this build run with `-look quic -look-site`. A `tsubasa://` link
  carries it as `look=quic&sni=NAME`, each node has its own, the node check
  measures such a node by that handshake, and the panel's settings have both
  fields. tsubasa's changelog has what was measured and what the look does
  not do.
- **Fake-TCP on Windows** (`transport = "faketcp"`), through WinDivert:
  `WinDivert.dll` and `WinDivert64.sys` (from WinDivert's own release, 2.2.2)
  go beside `yamabiko.exe`, and yamabiko runs as administrator.
  `deploy/yamabiko-windows.md` has the steps. On one Windows 11 computer with
  Secure Boot on it carried 22 to 27 Mbit/s against UDP's 53 to 64 on the same
  path, which carried plain TCP at about 1: what held it was the path's way
  with TCP, not the client.
- **Fake-TCP with a look.** `look = "tls"` with `transport = "faketcp"`: the
  flow opens as a browser's TLS handshake, its SYN carries a token the exit
  knows its clients by, and to anyone else the exit's port is closed or, with
  the exit's `-look-site`, is the site. yamabiko warns at start when a
  fake-TCP flow would open with bytes that look random (no look, and no
  `obfs.prefix = "tls"`).
- **A new session on a port that answers.** With an exit on a range of ports,
  yamabiko remembers them: when the port its session began on stops answering
  -- a censor blocks a judged flow's port for some minutes -- the next
  session goes to a port whose flow carries the traffic, or, after a
  handshake that is not answered, to the exit's next port. Over fake-TCP too,
  with an exit of this build on a range.

- **The board draws what each track carried, and each lane to its node.**
  With several paths, a track's row shows the datagrams it carried over the
  last two minutes, every track against one scale: which of them has the
  traffic can be seen, and since when. A lane's row is a line to the node it
  is set to: whole where the lane is there, in dashes where it waits for the
  node or is closed. A closed lane says how many packets it has refused.

- **The panel's settings are a form throughout.** The Settings page had
  the exits, the nodes, the lanes and the rules as lines of text to be
  written as the file writes them, and a dozen keys were not in it at all.
  It is now seven sections -- servers, routing, names, adapter or proxy,
  wire, loss repair, upkeep -- and every key of the file is a control of its
  kind: a switch, a choice, a number, a length of time with its unit, a list
  to add to and take from, rows for an exit's name and address, a lane and
  its server, a range and where it goes. A server is its fields in a dialog
  (name, address, password, transport, obfuscation or look), and a link
  pasted in becomes one; a server that is not changed keeps its link as it
  was written, so that a subscription still knows its own. Keys the form
  did not have before: the adapter's resolvers, IPv6, the names desk's
  resolvers, network and time to keep answers, streams, the gateway, the
  proxy's networks and devices without keys, the loss left after repair and
  the request for more, the log's detail. The password can be set there,
  and is never sent to the panel. What the file leaves out is shown as what
  yamabiko takes in its place, and stays left out until it is changed. A
  form that could not be read cannot be saved over the file.

### Fixed

- **Streams after the exit restarts.** yamabiko kept its stream connection
  across a new session to the same exit, which a restarted exit no longer
  had: every connection through it failed for as long as the exit went on
  answering. Both ends now see it and start afresh; between two network
  namespaces requests were answered again 6 s after a restart, where none was
  in the 150 s after.
- **A fake-TCP rule left behind on Linux.** yamabiko ended before its
  fake-TCP wire had closed and taken its firewall rule away; it now waits for
  its wires, two seconds at most.
- **A reset from the path no longer ends a fake-TCP flow** unless it is at the
  very byte expected next, as RFC 5961 has real stacks do.

### After the tag

The archives and the iOS package were built again from a commit after the
tag, with tsubasa's fix below.

- **Fixed: speed tests no longer stall every connection after them.** A
  stream reset with data still on its way to yamabiko kept that data counted
  against the connection's window: a speed test, which drops its connections
  when it is done, wore the window away, and then nothing came on any
  stream until the session was made again. All that arrives of a reset
  stream is now taken as read (tsubasa's changelog has the measurements).
- **An example of routing by lanes**, `deploy/yamabiko-lanes.toml.example`.

## 1.0.0-rc.2.5 — 2026-12-16

The last package before rc.3. It needs tsubasa 1.0.0-rc.2.5 to build; a
server of any release candidate works with it.

### New

- **Lanes: more than one exit at a time.** A lane is a name for a choice of
  exit. `[lanes]` sets each to one of the nodes, and a rule of `route.rules`
  that ends in a lane's name, where it could say `proxy`, sends what it rules
  through the tunnel by that node: `suffix,example.org,work`,
  `list,work.txt,work`, `cidr,203.0.113.0/24,work`. Everything else goes by
  the node in use, as before. A lane's node runs beside the one in use on a
  session of its own, and one that carries nothing sends keepalives only. A
  name's lane is decided at its DNS question, which goes by the lane's node
  too, so that the name resolves as it does from there; no address is made
  up. While a lane's node does not answer, the lane's connections are refused
  and go by no other node. `POST /switch?exit=NODE&lane=LANE` sets a lane to
  another node without a restart, the connections under way finishing where
  they are; `/status` lists the lanes; the panel shows them on the board,
  offers them in a rule's choice and has them in the form. Lanes need `nodes`
  and the adapter.
- **iOS, a preview.** `mobile/` has the proxy mode as a framework for iOS
  and a trial application around it: a configuration, Start and Stop, a
  fetch through the proxy with its time and rate, the log, and a report to
  paste into an issue, with the password, the keys and every address left
  out. It is a proxy on the phone itself, not a VPN: what is pointed at it
  goes through the tunnel, the rest does not. The release carried the
  application unsigned until the package of *Added after the tag* took its
  place; `mobile/README.md` says how to put it on a phone, what has been
  checked and what has not.

### Fixed

- **An idle client kept a processor busy** where the server takes streams:
  see tsubasa's changelog. An idle rc.2.1 client on a machine of two
  processors took 40 s of processor time in 30 s; this one takes 0.03 s.
- The other repairs to streams in tsubasa 1.0.0-rc.2.5 are yamabiko's as
  well: it sends its uploads through the same code.

### Changed

- **A warning at start** for a UDP or fake-TCP node used without `obfs`.

### Added after the tag

- **macOS.** The adapter mode runs on macOS (tsubasa's new adapter there: a
  utun, FreeBSD's routes, resolvers set with `networksetup`), tested on a
  Mac end to end against an exit on the same machine; the README's limits
  say what was run and what was not. The release's macOS archives are
  built from the commit that has it. `go install` of the tag
  `v1.0.0-rc.2.5` builds the proxy mode alone on a Mac.
- **iOS as a VPN: written and compiled, not run.** `mobile/vpn` is yamabiko
  as the system's VPN service on iOS, an application and its packet tunnel
  extension, so that every application's traffic goes through the tunnel
  and goes on when the application is not in front. Under it is the adapter
  mode over an adapter the system owns (`yamabiko.RunTunnel`): the same
  tunnel, names, streams and lanes, with no call that changes the system.
  What a desktop does with routes is done per packet: the system is asked
  to keep the direct networks outside the adapter, and what arrives for one
  all the same is sent out by the client itself (`route.split = "client"`
  takes everything in from the start). The core is tested on a desktop, and
  the build compiles the application and its extension. **Nothing has run
  on a phone**, and signing it needs membership of the Apple Developer
  Program: a free Apple ID is not given the capability. The release page
  carries it unsigned (`yamabiko-vpn-unsigned.ipa`) in place of the trial
  application's package, which is no longer offered there: a proxy inside
  one application was of no use to the others on the phone. Its source
  stays in `mobile/trial`, where the build runs it in a simulator.
  `mobile/vpn/README.md` says what is checked and what is not.

### Fixed after the tag

- **The panel's Start button did nothing on Windows** where yamabiko needs
  administrator rights, which is the adapter mode. The panel asks for the
  rights through PowerShell and started it detached; a PowerShell with no
  console runs nothing and ends as if all were well, so no prompt came and
  yamabiko was not started. It is now started with a console that is not
  shown, and a start that is refused or fails is said in the panel. The
  release's Windows archive has been replaced by one whose panel has the
  fix, beside the `yamabiko.exe` of the tag; the release page says which
  archive is which. Run in testing: PowerShell as the panel starts it, and
  the panel's command without its request for rights. The system's prompt
  for rights was answered by no one there. The Windows archives of rc.2
  and rc.2.1 keep the fault: with them, start `yamabiko.exe` from a
  terminal opened as Administrator, and the panel finds it.

## 1.0.0-rc.2.1 — 2026-12-15

rc.2 built against tsubasa 1.0.0-rc.2.1, whose streams no longer stand still
on a path losing a fifth of its packets (see tsubasa's changelog): yamabiko
sends uploads through the same code. Nothing else changes; a server of any
release candidate works with it.

## 1.0.0-rc.2 — 2026-12-14

The second release candidate. It needs tsubasa 1.0.0-rc.2 to build; a server
of either release candidate works with it.

### New

- **TCP as streams.** Where the server runs with `-streams`, a TCP
  connection ends in yamabiko and the server opens it again, with one layer
  retransmitting instead of two; see tsubasa's changelog. `streams.tcp =
  false` keeps TCP in packets. UDP stays in packets, where the tunnel's loss
  recovery protects it; `streams.udp = true` sends it as datagrams on the
  stream connection instead, which lost more when measured.
- **Moves without a restart.** With the adapter, moving to another exit or
  node reaches the new one beside the one in use and moves once it answers.
  New connections use the new one; those under way finish where they began.
  Nodes, each with its own password and transport, no longer take a restart.
  `/switch` answers with what moved, and `/status` lists what is finishing.
- **The proxy for the devices at home.** With `socks-listen` on an address
  the local network reaches, the proxy serves the private networks the
  machine is on and nothing else. A device can be given a key (`yamabiko
  -new-key NAME`, or the panel's Devices page, which shows it as a QR code);
  keys are made and revoked while it runs (`/socks/keys`, `/socks/qr`).
  SOCKS5 carries UDP too (UDP ASSOCIATE).
- **The gateway of a home network** (Linux, `gateway.enabled`): devices that
  take the machine as their gateway are carried as its own traffic is, their
  DNS sorted name by name.
- **DNS answers are kept** and given again while they are renewed
  (`names.serve-stale`), so that a name asked often is answered at once.
- **An exit at an IPv6 address.**
- **The panel** speaks English, Chinese and Japanese, has a Devices page,
  shows a move as a change of trains, and is its own title bar. The Windows
  archive carries the panel beside yamabiko.
- **FreeBSD:** the adapter and the proxy, without routing by application,
  the gateway or the panel. README's *Limits* says what was tried there.
- **Packages:** manifests for winget, Chocolatey and Nixpkgs in
  `packaging/`.

### Fixed

- **Windows: direct traffic and new sessions went through the tunnel** on a
  machine where a disconnected adapter still had a default route (Wi-Fi
  switched off beside a cable, for one). The routes that keep direct
  addresses and the servers off the tunnel were made on that adapter and had
  no effect, so addresses meant to go direct went through the tunnel, and a
  reconnect or a move opened its session inside the tunnel. The gateway is
  now chosen among connected adapters, by metrics read rightly, and
  yamabiko's own sockets are bound to the way out besides; a move whose
  socket would still leave by the adapter is refused, in words.

## 1.0.0-rc.1 — 2026-12-12

The first release candidate, and the first under this name in a repository of
its own: until now yamabiko was developed inside tsubasa's.

It is released under the PolyForm Noncommercial License 1.0.0: free to use,
change and pass on for any noncommercial purpose; commercial use needs a
licence from the author (see the README).

### What 1.x promises

- **Config keys** keep their names and meaning. New ones may be added.
- **The control address's endpoints** (`/status`, `/switch`, `/config`,
  `/connections`, `/nodes`, `/subscription`, `/logs`, `/quit`) keep their
  paths and the fields they return. New fields may be added.
- **Not covered:** anything marked experimental below.

### What is in it

- A client for tsubasa tunnels on Windows and Linux: a network adapter that
  carries all traffic, or a local SOCKS5 / HTTP-CONNECT proxy that needs no
  privileges.
- Split routing by destination (domestic addresses direct, the rest
  tunnelled; your own ranges and rules) and by application.
- Several servers, switched without taking the adapter down, and left by
  themselves when the one in use goes silent.
- A subscription: a URL that serves a list of servers, remembered and
  fetched again on request.
- Names sorted at the DNS question: rules by name, suffix, keyword or list
  file, and names no rule names sorted by asking, through the tunnel, what a
  client on a domestic network would be told, a whole site at a time. Real answers only,
  and a route for a single address where its name is to go the other way.
  What the probes found is kept across restarts, encrypted for the user.
- Every transport tsubasa has: UDP, UDP over several paths at once, a TLS
  stream, UDP under a TCP header (Linux).
- A local control address and a desktop panel over it: every server's
  condition, the session's paths, traffic, the log, the settings, and
  starting, stopping and restarting yamabiko.

### Experimental

- **The `direct` group of per-application routing.** See README's limits.
- **`cc.enabled`, congestion control.** tsubasa's; off by default.

### Known limitations

README's *Limits* section is the full list. The one a first user meets: the
tunnel carries IPv4, and IPv6 is refused while it is up so that applications
fall back; on Windows a TCP connection learns of the refusal after about two
seconds and a UDP application is not told at all.
