import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yamabiko_trial/app_state.dart';
import 'package:yamabiko_trial/config.dart';
import 'package:yamabiko_trial/models.dart';

void main() {
  group('name rules', () {
    test('a rule renders its route.rules line and parses back', () {
      final r = NameRule('suffix', 'example.com', 'proxy');
      expect(r.line, 'suffix,example.com,proxy');
      final back = NameRule.parse(r.line);
      expect(back, isNotNull);
      expect(back!.kind, 'suffix');
      expect(back.value, 'example.com');
      expect(back.verdict, 'proxy');
    });

    test('aliases and address rules', () {
      final r = NameRule.parse('domain-suffix,example.org,reject')!;
      expect(r.kind, 'suffix');
      expect(r.verdict, 'block');
      // IP 规则也是规则：mihomo 的 IP-CIDR 别名认作本地的 cidr
      final cidr = NameRule.parse('ip-cidr,1.0.0.0/8,direct')!;
      expect(cidr.kind, 'cidr');
      expect(cidr.value, '1.0.0.0/8');
      expect(cidr.isAddress, isTrue);
      expect(NameRule.parse('cidr,1.0.0.0/8,block')!.line, 'cidr,1.0.0.0/8,block');
      final regex = NameRule.parse('domain-regex,^ad[0-9]+,block')!;
      expect(regex.kind, 'regex');
      expect(NameRule.kinds.contains('regex'), isTrue);
      expect(NameRule.kinds.contains('cidr'), isTrue);
      expect(NameRule.parse('nonsense'), isNull);
    });

    test('a list rule keeps its path and says it is a list', () {
      final r = NameRule.parse('list,/data/user/0/x/files/lists/gfw.txt,proxy');
      expect(r, isNotNull);
      expect(r!.isList, isTrue);
      expect(r.kind, NameRule.listKind);
      expect(r.value, '/data/user/0/x/files/lists/gfw.txt');
      expect(r.line, 'list,/data/user/0/x/files/lists/gfw.txt,proxy');
      expect(NameRule.kinds.contains('list'), isFalse); // not hand-typed
    });

    test('json round trip and rejection', () {
      final r = NameRule.fromJson({
        'kind': 'keyword',
        'value': 'gift',
        'verdict': 'block',
      });
      expect(r, isNotNull);
      expect(r!.line, 'keyword,gift,block');
      expect(
        NameRule.fromJson({'kind': 'x', 'value': 'a', 'verdict': 'proxy'}),
        isNull,
      );
      expect(
        NameRule.fromJson({'kind': 'suffix', 'value': ' ', 'verdict': 'proxy'}),
        isNull,
      );
    });

    test('default service rules are added once and keep user overrides', () {
      final rules = withDefaultNameRules([
        NameRule('suffix', 'openai.com', 'direct'),
      ]);
      expect(rules.where((r) => r.value == 'openai.com'), hasLength(1));
      expect(
        rules.firstWhere((r) => r.value == 'openai.com').verdict,
        'direct',
      );
      expect(withDefaultNameRules(rules).length, rules.length);
      for (final domain in kDefaultNameRuleDomains) {
        expect(
          rules.any((r) => r.kind == 'suffix' && r.value == domain),
          isTrue,
          reason: 'missing default rule for $domain',
        );
      }
    });
  });

  group('names report', () {
    test('decodes what the desk reports', () {
      final rep = NamesReport.tryDecode(
        jsonEncode({
          'enabled': true,
          'stats': {
            'questions': 12,
            'direct': 3,
            'proxy': 7,
            'blocked': 2,
            'rules': 3,
          },
          'recent': [
            {
              'at': '2026-12-19T12:00:00Z',
              'name': 'chatgpt.com',
              'type': 'A',
              'verdict': 'proxy',
              'by': 'probe',
              'count': 2,
            },
            {
              'name': 'example.org',
              'verdict': 'proxy',
              'by': 'suffix,example.org,work',
              'lane': 'work',
              'count': 1,
            },
          ],
        }),
      );
      expect(rep, isNotNull);
      expect(rep!.stat('questions'), 12);
      expect(rep.stat('rules'), 3);
      expect(rep.recent, hasLength(2));
      expect(rep.recent.first.name, 'chatgpt.com');
      expect(rep.recent.first.verdict, 'proxy');
      expect(rep.recent.first.by, 'probe');
      expect(rep.recent.last.lane, 'work');
    });

    test('a desk that is off is no report', () {
      expect(NamesReport.tryDecode('{"enabled": false}'), isNull);
      expect(NamesReport.tryDecode('not json'), isNull);
    });
  });

  group('lanes and flows', () {
    test('lanes decode from a status body', () {
      final ls = LaneView.listFromStatus(
        jsonEncode({
          'active': 'HK',
          'lanes': [
            {
              'name': 'work',
              'exit': 'JP',
              'on': 'JP',
              'rtt_ms': 42,
              'loss': 0.02,
              'connections': 5,
            },
            {
              'name': 'media',
              'exit': 'US',
              'closed': true,
              'problem': 'not a node of the config',
            },
          ],
        }),
      );
      expect(ls, hasLength(2));
      expect(ls.first.name, 'work');
      expect(ls.first.exit, 'JP');
      expect(ls.first.rttMs, 42);
      expect(ls.first.connections, 5);
      expect(ls[1].closed, isTrue);
      expect(ls[1].problem, 'not a node of the config');
      expect(LaneView.listFromStatus('{"active":"HK"}'), isEmpty);
    });

    test('flows decode from GET /flows', () {
      final fs = FlowRow.listFrom(
        jsonEncode([
          {
            'proto': 'tcp',
            'local': '10.9.0.2:40000',
            'remote': '91.108.56.117:443',
            'route': 'proxy',
            'app': 'Telegram',
            'host': 'telegram.org',
            'up': 100,
            'down': 900,
            'seen_ms': 30,
          },
        ]),
      );
      expect(fs, hasLength(1));
      expect(fs.first.app, 'Telegram');
      expect(fs.first.host, 'telegram.org');
      expect(fs.first.total, 1000);
    });
  });

  group('config with rules and lanes', () {
    const n = NodeConfig(
      name: 'HK',
      server: '198.51.100.10:15300',
      password: 'p',
    );

    test('name rules go into route.rules', () {
      final t = buildConfig(
        n,
        split: SplitMode.rule,
        nameRules: [
          NameRule('suffix', 'example.com', 'proxy'),
          NameRule('keyword', 'ads', 'block'),
        ],
      );
      expect(
        t,
        contains('rules = ["suffix,example.com,proxy", "keyword,ads,block"]'),
      );
      expect(t, contains('china-direct = true'));
      expect(t, isNot(contains('[lanes]')));
    });

    test('lanes switch the config to nodes and add the table', () {
      const jp = NodeConfig(
        name: 'JP',
        server: '203.0.113.7:15300',
        password: 'q',
        transport: 'tcp',
        obfsPrefix: 'tls',
        sni: 'a.example',
      );
      final t = buildConfig(
        n,
        split: SplitMode.rule,
        nameRules: [NameRule('suffix', 'example.org', 'work')],
        lanes: {'work': 'JP'},
        nodes: [n, jp],
      );
      expect(t, contains('nodes = ['));
      expect(t, contains('active = "HK"'));
      expect(t, isNot(contains('exits =')));
      expect(t, contains('[lanes]\nwork = "JP"'));
      expect(t, contains('tsubasa://'));
      // the lane's node is in the list with its own transport and TLS name
      expect(t, contains('transport=tcp'));
      expect(t, contains('sni=a.example'));
      expect(t, contains('obfs=tls'));
    });

    test('lanes without nodes leave the exits config as it was', () {
      final t = buildConfig(n, split: SplitMode.rule, lanes: {'work': 'JP'});
      expect(t, contains('exits = ['));
      expect(t, isNot(contains('[lanes]')));
    });

    test('a rule that targets a node gets a generated lane to it', () {
      const jp = NodeConfig(
        name: '东京 01',
        server: '203.0.113.7:15300',
        password: 'q',
      );
      final lane = nodeLaneName(jp.name);
      expect(lane, matches(RegExp(r'^nd_[0-9a-f]{10}$')));
      expect(isAutoLaneName(lane), isTrue);
      expect(isAutoLaneName('work'), isFalse);
      expect(nodeLaneName(jp.name), lane); // stable across builds
      expect(nodeLaneName(n.name), isNot(lane));

      final rules = [
        NameRule('suffix', 'example.org', lane),
        NameRule('domain', 'www.example.org', lane),
      ];
      final eff = effectiveLanes(rules: rules, lanes: const {}, nodes: [n, jp]);
      expect(eff, {lane: '东京 01'});
      final t = buildConfig(
        n,
        split: SplitMode.rule,
        nameRules: rules,
        lanes: const {},
        nodes: [n, jp],
      );
      expect(t, contains('nodes = ['));
      expect(t, contains('active = "HK"'));
      expect(t, isNot(contains('exits =')));
      expect(t, contains('[lanes]\n$lane = "东京 01"'));
      expect(t, contains('suffix,example.org,$lane'));
      expect(t, contains('domain,www.example.org,$lane'));

      // 节点没了，生成的通道也不存在：规则不会指向不存在的通道
      expect(
        effectiveLanes(rules: rules, lanes: const {}, nodes: [n]),
        isEmpty,
      );
      final kept = effectiveLanes(
        rules: rules,
        lanes: const {'work': 'HK'},
        nodes: [n, jp],
      );
      expect(kept, {'work': 'HK', lane: '东京 01'});
    });

    test('regex and IP-CIDR rules go into route.rules as written', () {
      final t = buildConfig(
        n,
        split: SplitMode.rule,
        nameRules: [
          NameRule('regex', r'^ad[0-9]+\.example', 'block'),
          NameRule('cidr', '198.51.100.0/24', 'block'),
          NameRule('cidr', '203.0.113.9/32', nodeLaneName('HK')),
        ],
        nodes: [n],
      );
      expect(
        t,
        contains(
          'rules = ["regex,^ad[0-9]+\\\\.example,block", "cidr,198.51.100.0/24,block", "cidr,203.0.113.9/32,${nodeLaneName('HK')}"]',
        ),
      );
      expect(t, contains('nodes = ['));
    });
  });

  group('subscription text', () {
    test('plain links, comments skipped', () {
      final nodes = AppState.parseSubscriptionText(
        'tsubasa://pw@1.2.3.4:15300?obfs=quic#Tokyo\n'
        '# comment\n'
        'tsubasa://pw@5.6.7.8:443?obfs=tls&transport=tcp&sni=a.b#Osaka\n',
      );
      expect(nodes, hasLength(2));
      expect(nodes.first.name, 'Tokyo');
      expect(nodes.first.obfs, isTrue);
      expect(nodes.first.obfsPrefix, 'none');
      expect(nodes.last.name, 'Osaka');
      expect(nodes.last.transport, 'tcp');
      expect(nodes.last.sni, 'a.b');
    });

    test('base64-wrapped list', () {
      final body = base64Encode(utf8.encode('tsubasa://pw@1.2.3.4:15300#A\n'));
      final nodes = AppState.parseSubscriptionText(body);
      expect(nodes, hasLength(1));
      expect(nodes.first.name, 'A');
    });

    test('no links at all', () {
      expect(AppState.parseSubscriptionText('nothing here'), isEmpty);
    });
  });
}
