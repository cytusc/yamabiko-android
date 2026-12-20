// Yamabiko Android client — the 分流 (split) page: the routing rules (name and
// address rules → direct / default tunnel / block / a node of their own, the
// mihomo way), the lanes (each a rule's own exit) and the live connections
// the ledger counts.
//
// It is a tab of the main shell (to the right of 仪表盘) and can still be
// pushed from 设置, where it gets an AppBar with a back button.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

class SplitPage extends StatefulWidget {
  /// True when the page is one of the shell's tabs (PageHeader instead of an
  /// AppBar).
  final bool embedded;
  const SplitPage({super.key, this.embedded = false});

  @override
  State<SplitPage> createState() => _SplitPageState();
}

class _SplitPageState extends State<SplitPage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return LiveBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, widget.embedded ? 2 : 10, 16, 8),
              child: SegmentedControl<int>(
                values: const [0, 1, 2],
                labels: const ['规则', '通道', '连接'],
                value: _tab,
                onChanged: (v) => setState(() => _tab = v),
              ),
            ),
            Expanded(
              child: switch (_tab) {
                0 => const _NamesView(),
                1 => const _LanesView(),
                _ => const _ConnectionsView(),
              },
            ),
          ],
        );
        if (!widget.embedded) {
          return Scaffold(
            appBar: AppBar(title: const Text('分流')),
            body: body,
          );
        }
        return SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PageHeader(title: '分流'),
              Expanded(child: body),
            ],
          ),
        );
      },
    );
  }
}

// --------------------------------------------------------------- 规则 (rules)

/// The verdicts a rule may give, in words.
String nameVerdictLabel(String verdict) => switch (verdict) {
  'direct' => '直连',
  'domestic' => '直连·自动',
  'proxy' => '当前节点转发',
  'foreign' => '隧道·自动',
  'block' => '拦截',
  _ => '按地址',
};

/// A rule kind's short tag, e.g. 后缀 / 关键词 / IP 段.
String ruleKindLabel(String kind) => switch (kind) {
  'suffix' => '后缀',
  'domain' => '域名',
  'keyword' => '关键词',
  'regex' => '正则',
  'cidr' => 'IP 段',
  'list' => '列表',
  _ => kind,
};

/// The kinds offered in the rule editor, named after their mihomo rules.
const _kKindTitles = <String, String>{
  'suffix': '域名后缀 · DOMAIN-SUFFIX',
  'domain': '完整域名 · DOMAIN',
  'keyword': '关键词 · DOMAIN-KEYWORD',
  'regex': '正则 · DOMAIN-REGEX',
  'cidr': 'IP 段 · IP-CIDR',
};

const _kKindHints = <String, String>{
  'suffix': 'example.com（它和所有子域名）',
  'domain': 'www.example.com（只此一个）',
  'keyword': 'ads（名字里含这个词）',
  'regex': r'^ad[0-9]+\.example',
  'cidr': '1.2.3.0/24 或单个 IPv4',
};

/// Normalizes what was typed for an IP 段 rule to an IPv4 CIDR; returns the
/// reason in the second place when it is not one. A bare IPv4 address is a
/// /32 host rule.
(String?, String?) _normalizeCidr(String raw) {
  var v = raw.trim();
  if (v.isEmpty) return (null, '请输入 IPv4 网段，如 1.2.3.0/24');
  var bits = 32;
  final slash = v.indexOf('/');
  if (slash >= 0) {
    final b = int.tryParse(v.substring(slash + 1));
    if (b == null) return (null, '掩码位数应在 0-32');
    bits = b;
    v = v.substring(0, slash);
  }
  final octets = v.split('.');
  if (octets.length != 4) return (null, 'IPv4 网段格式如 1.2.3.0/24');
  final parts = <int>[];
  for (final o in octets) {
    final n = o.isEmpty ? null : int.tryParse(o);
    if (n == null || n < 0 || n > 255) {
      return (null, 'IPv4 地址每段应在 0-255');
    }
    parts.add(n);
  }
  if (bits < 0 || bits > 32) return (null, '掩码位数应在 0-32');
  return ('${parts.join('.')}/$bits', null);
}

/// The colour a rule's target is shown in.
Color _targetColor(BuildContext context, AppState s, String verdict) {
  if (verdict == 'direct') return YamabikoColors.green;
  if (verdict == 'block') return YamabikoColors.red;
  if (verdict == 'proxy') return YamabikoColors.orange;
  return s.allLanes.containsKey(verdict)
      ? YamabikoColors.orange
      : YamabikoColors.muted(context);
}

/// Why a verdict was reached, in words.
String nameReasonLabel(String verdict, String by) {
  if (by == 'probe') {
    return verdict == 'domestic' ? '探测：国内' : '探测：国外';
  }
  if (by == 'site') return '同站';
  if (by.isEmpty) return '无规则';
  return '规则 $by';
}

Color _verdictColor(BuildContext context, String verdict) => switch (verdict) {
  'direct' || 'domestic' => YamabikoColors.green,
  'proxy' || 'foreign' => YamabikoColors.orange,
  'block' => YamabikoColors.red,
  _ => YamabikoColors.muted(context),
};

class _NamesView extends StatefulWidget {
  const _NamesView();

  @override
  State<_NamesView> createState() => _NamesViewState();
}

class _NamesViewState extends State<_NamesView> {
  final TextEditingController _try = TextEditingController();
  String _tryResult = '';
  bool _trying = false;
  bool _packBusy = false;
  bool _packOpen = false;

  /// 最近判定 is kept folded: the list changes on every tick and nobody
  /// reads it while picking rules; a tap opens it.
  bool _recentOpen = false;

  @override
  void dispose() {
    _try.dispose();
    super.dispose();
  }

  Future<void> _doTry() async {
    final name = _try.text.trim();
    if (name.isEmpty) return;
    setState(() {
      _trying = true;
      _tryResult = '';
    });
    try {
      final (verdict, by) = await AppState.instance.tryName(name);
      if (!mounted) return;
      setState(() {
        _tryResult =
            '$name → ${nameVerdictLabel(verdict)}（${nameReasonLabel(verdict, by)}）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _tryResult = '查不了：$e');
    } finally {
      if (mounted) setState(() => _trying = false);
    }
  }

  /// Pulls the pack's manifest, downloads what changed, and refreshes the
  /// China network list at the same time.
  Future<void> _updatePack() async {
    if (_packBusy) return;
    final s = AppState.instance;
    setState(() => _packBusy = true);
    final err = await s.refreshRulesPack();
    final rbErr = await s.refreshRuleBook();
    if (!mounted) return;
    setState(() => _packBusy = false);
    final msg = err.isNotEmpty
        ? '规则包更新失败：$err'
        : (rbErr.isNotEmpty
              ? '国内网段更新失败：$rbErr'
              : '规则包已更新（${s.rulesPackVersion.isEmpty ? '—' : s.rulesPackVersion} · '
                    '${_comma(s.rulesPackTotal)} 条）');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _editRule([int? index]) async {
    final s = AppState.instance;
    var kind = index == null ? 'suffix' : s.nameRules[index].kind;
    if (!NameRule.kinds.contains(kind)) kind = 'suffix';

    // What the 走向 picker shows for a rule's verdict: direct / proxy / block,
    // a node the user picks by index (stored as its generated lane), or one
    // of the lanes made by hand.
    String targetFor(String verdict) {
      if (NameRule.verdicts.contains(verdict)) return verdict;
      if (s.lanes.containsKey(verdict)) return 'lane:$verdict';
      final i = s.nodes.indexWhere((n) => nodeLaneName(n.name) == verdict);
      return i >= 0 ? 'node:$i' : 'proxy';
    }

    var target = targetFor(index == null ? 'proxy' : s.nameRules[index].verdict);
    final valueCtrl = TextEditingController(
      text: index == null ? '' : s.nameRules[index].value,
    );
    String? error;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(index == null ? '添加规则' : '编辑规则'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                    labelText: '规则类型',
                  ),
                  items: [
                    for (final k in NameRule.kinds)
                      DropdownMenuItem(
                        value: k,
                        child: Text(
                          _kKindTitles[k] ?? k,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setLocal(() {
                    kind = v ?? kind;
                    error = null;
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: valueCtrl,
                  keyboardType: TextInputType.text,
                  autocorrect: false,
                  enableSuggestions: true,
                  decoration: InputDecoration(
                    hintText: _kKindHints[kind],
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: target,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                    labelText: '走向',
                  ),
                  items: [
                    for (final v in NameRule.verdicts)
                      DropdownMenuItem(
                        value: v,
                        child: Text(nameVerdictLabel(v)),
                      ),
                    for (var i = 0; i < s.nodes.length; i++)
                      DropdownMenuItem(
                        value: 'node:$i',
                        child: Text(
                          '节点 ${s.nodes[i].name}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    for (final lane in s.lanes.keys.toList()..sort())
                      DropdownMenuItem(
                        value: 'lane:$lane',
                        child: Text(
                          '通道 $lane → ${s.lanes[lane]}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setLocal(() => target = v ?? target),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: YamabikoColors.red,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                var v = valueCtrl.text.trim();
                String? err;
                if (v.isEmpty) {
                  err = '请输入规则内容';
                } else if (v.contains(',')) {
                  err = '不能包含逗号';
                } else if (kind == 'cidr') {
                  final (norm, why) = _normalizeCidr(v);
                  if (norm == null) {
                    err = why;
                  } else {
                    v = norm;
                  }
                } else if (v.contains(RegExp(r'\s'))) {
                  err = '不能包含空格';
                } else if (kind == 'regex') {
                  try {
                    RegExp(v);
                  } catch (_) {
                    err = '正则表达式写法不对';
                  }
                }
                if (err != null) {
                  setLocal(() => error = err);
                  return;
                }
                valueCtrl.text = v;
                Navigator.of(ctx).pop(true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) {
      valueCtrl.dispose();
      return;
    }
    final value = valueCtrl.text.trim();
    valueCtrl.dispose();
    String verdict;
    if (target.startsWith('node:')) {
      final i = int.tryParse(target.substring(5)) ?? -1;
      if (i < 0 || i >= s.nodes.length) return;
      verdict = nodeLaneName(s.nodes[i].name);
    } else if (target.startsWith('lane:')) {
      verdict = target.substring(5);
    } else {
      verdict = target;
    }
    final rule = NameRule(kind, value, verdict);
    final list = [...s.nameRules];
    if (index == null) {
      list.add(rule);
    } else {
      list[index] = rule;
    }
    await s.setNameRules(list);
  }

  String _ruleListVerdict(AppState s, RuleList list) {
    final suffix = '/lists/${list.file}';
    for (final rule in s.nameRules) {
      if (rule.isList && rule.value.endsWith(suffix)) return rule.verdict;
    }
    return list.verdict;
  }

  Future<void> _pickRuleList(RuleList list) async {
    final s = AppState.instance;
    final suffix = '/lists/${list.file}';
    final index = s.nameRules.indexWhere(
      (rule) => rule.isList && rule.value.endsWith(suffix),
    );
    if (index < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('规则还没有下载，请先更新规则包')),
      );
      return;
    }

    final current = s.nameRules[index].verdict;
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Text(
                list.title,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
            for (final target in const ['direct', 'proxy', 'block'])
              ListTile(
                title: Text(nameVerdictLabel(target)),
                trailing: current == target
                    ? const Icon(Icons.check, color: YamabikoColors.green)
                    : null,
                onTap: () => Navigator.of(ctx).pop(target),
              ),
            for (final node in s.nodes)
              ListTile(
                title: Text('节点 ${node.name}'),
                subtitle: Text(
                  node.server,
                  style: const TextStyle(fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: current == nodeLaneName(node.name)
                    ? const Icon(Icons.check, color: YamabikoColors.green)
                    : null,
                onTap: () => Navigator.of(ctx).pop(nodeLaneName(node.name)),
              ),
          ],
        ),
      ),
    );
    if (picked == null || picked == current) return;
    final rules = [...s.nameRules];
    final old = rules[index];
    rules[index] = NameRule(old.kind, old.value, picked);
    await s.setNameRules(rules);
  }

  Future<void> _removeRule(int index) async {
    final s = AppState.instance;
    final list = [...s.nameRules]..removeAt(index);
    await s.setNameRules(list);
  }

  @override
  Widget build(BuildContext context) {
    return LiveBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final s = AppState.instance;
        final rep = s.namesReport;
        // The pack's lists are not shown one by one: only hand-written rules.
        final manual = [
          for (var k = 0; k < s.nameRules.length; k++)
            if (!s.nameRules[k].isList) (k, s.nameRules[k]),
        ];
        return ListView(
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            if (rep != null)
              AppCard(
                child: Wrap(
                  spacing: 18,
                  runSpacing: 8,
                  children: [
                    _Num(label: '查询', value: rep.stat('questions')),
                    _Num(
                      label: '直连',
                      value: rep.stat('direct') + rep.stat('domestic'),
                    ),
                    _Num(
                      label: '隧道',
                      value: rep.stat('proxy') + rep.stat('foreign'),
                    ),
                    _Num(label: '拦截', value: rep.stat('blocked')),
                    _Num(label: '规则', value: rep.stat('rules')),
                  ],
                ),
              ),
            AppCard(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _try,
                    keyboardType: TextInputType.text,
                    autocorrect: false,
                    enableSuggestions: true,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _doTry(),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: '输入域名试一下，如 chatgpt.com',
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _tryResult.isEmpty
                              ? '看这个域名会走哪条路、为什么（不动网络）'
                              : _tryResult,
                          style: TextStyle(
                            fontSize: 12,
                            color: YamabikoColors.muted(context),
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _trying ? null : _doTry,
                        child: const Text('查一下'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '常驻规则',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: YamabikoColors.muted(context),
                      ),
                    ),
                  ),
                  if (_packBusy)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    TextButton(
                      onPressed: _updatePack,
                      child: Text(
                        '立即更新',
                        style: TextStyle(
                          color: YamabikoColors.green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Column(
                children: [
                  InkWell(
                    onTap: () => setState(() => _packOpen = !_packOpen),
                    child: ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      title: Text(
                        '规则包（${kRuleLists.length} 个列表）',
                        style: const TextStyle(fontSize: 14),
                      ),
                      subtitle: Text(
                        s.rulesPackVersion.isEmpty
                            ? '还没有下载 · 点右上角「立即更新」'
                            : '${_comma(s.rulesPackTotal)} 条 · 更新于 ${s.rulesPackVersion} · 每天检查更新',
                        style: TextStyle(
                          fontSize: 11,
                          color: YamabikoColors.muted(context),
                        ),
                      ),
                      trailing: Icon(
                        _packOpen ? Icons.expand_less : Icons.expand_more,
                        size: 20,
                        color: YamabikoColors.muted(context),
                      ),
                    ),
                  ),
                  if (_packOpen)
                    for (final l in kRuleLists) ...[
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      InkWell(
                        onTap: () => _pickRuleList(l),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l.title,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              Text(
                                s.targetLabel(_ruleListVerdict(s, l)),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: _targetColor(
                                    context,
                                    s,
                                    _ruleListVerdict(s, l),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 68,
                                child: Text(
                                  '${_comma(s.rulesPackCounts[l.file] ?? l.count)} 条',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: YamabikoColors.muted(context),
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: YamabikoColors.muted(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    title: const Text('国内网段', style: TextStyle(fontSize: 14)),
                    subtitle: Text(
                      '${_comma(s.chnrouteCount)} 条 · '
                      '${s.chnrouteDate.isEmpty ? '—' : s.chnrouteDate} · '
                      '每 7 天自动更新 → 直连',
                      style: TextStyle(
                        fontSize: 11,
                        color: YamabikoColors.muted(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '规则（${manual.length}）',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: YamabikoColors.muted(context),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _editRule(),
                    child: const Text('添加规则'),
                  ),
                ],
              ),
            ),
            if (manual.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 2, 22, 0),
                child: Text(
                  '每条规则自己选走向：直连、当前节点转发、拦截，或直接指定某个节点（如 节点 东京）。域名可按后缀、完整域名、关键词、正则匹配；IP 段按目标地址匹配。域名匹配优先级：完整域名 > 最长后缀 > 关键词 > 正则，手写规则优先于规则包。',
                  style: TextStyle(
                    fontSize: 12,
                    color: YamabikoColors.muted(context),
                    height: 1.4,
                  ),
                ),
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  children: [
                    for (var i = 0; i < manual.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 16, endIndent: 16),
                      ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        onTap: () => _editRule(manual[i].$1),
                        title: Row(
                          children: [
                            FeatureTag(ruleKindLabel(manual[i].$2.kind)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                manual[i].$2.value,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          s.targetLabel(manual[i].$2.verdict),
                          style: TextStyle(
                            fontSize: 12,
                            color: _targetColor(
                              context,
                              s,
                              manual[i].$2.verdict,
                            ),
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: '删除',
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: YamabikoColors.muted(context),
                          ),
                          onPressed: () => _removeRule(manual[i].$1),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            InkWell(
              onTap: () => setState(() => _recentOpen = !_recentOpen),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 14, 16, 6),
                child: Row(
                  children: [
                    Text(
                      '最近判定',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: YamabikoColors.muted(context),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        rep == null
                            ? '连接后显示'
                            : (rep.recent.isEmpty
                                  ? '暂无'
                                  : (_recentOpen
                                        ? '${rep.recent.length} 条'
                                        : '${rep.recent.length} 条 · 点开看')),
                        style: TextStyle(
                          fontSize: 12,
                          color: YamabikoColors.muted(context),
                        ),
                      ),
                    ),
                    Icon(
                      _recentOpen ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                      color: YamabikoColors.muted(context),
                    ),
                  ],
                ),
              ),
            ),
            if (!_recentOpen)
              const SizedBox(height: 6)
            else if (rep == null)
              Padding(
                padding: EdgeInsets.fromLTRB(22, 2, 22, 0),
                child: Text(
                  '连接后这里显示最近被问到的域名与它们的走向。',
                  style: TextStyle(
                    fontSize: 12,
                    color: YamabikoColors.muted(context),
                  ),
                ),
              )
            else if (rep.recent.isEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(22, 2, 22, 0),
                child: Text(
                  '还没有域名被问过。',
                  style: TextStyle(
                    fontSize: 12,
                    color: YamabikoColors.muted(context),
                  ),
                ),
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  children: [
                    for (final d in rep.recent.take(40))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              margin: const EdgeInsets.only(top: 5),
                              decoration: BoxDecoration(
                                color: _verdictColor(context, d.verdict),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    d.name,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      nameVerdictLabel(d.verdict),
                                      nameReasonLabel(d.verdict, d.by),
                                      if (d.lane.isNotEmpty)
                                        s.targetLabel(d.lane),
                                      if (d.count > 1) '×${d.count}',
                                    ].join(' · '),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: YamabikoColors.muted(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Num extends StatelessWidget {
  final String label;
  final int value;
  const _Num({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$value',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: YamabikoColors.muted(context)),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 通道 (lanes)

class _LanesView extends StatelessWidget {
  const _LanesView();

  Future<void> _addLane(BuildContext context) async {
    final s = AppState.instance;
    if (s.nodes.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先添加节点，再把通道设到节点上')));
      return;
    }
    final nameCtrl = TextEditingController();
    var node = s.nodes.first.name;
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新建通道'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtrl,
                keyboardType: TextInputType.text,
                autocorrect: false,
                enableSuggestions: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                  labelText: '通道名（字母、数字、-、_）',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: node,
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                  labelText: '节点',
                ),
                items: [
                  for (final n in s.nodes)
                    DropdownMenuItem(
                      value: n.name,
                      child: Text(n.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setLocal(() => node = v ?? node),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: YamabikoColors.red,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                final name = nameCtrl.text.trim().toLowerCase();
                if (!RegExp(r'^[a-z0-9_-]{1,32}$').hasMatch(name)) {
                  setLocal(() => error = '通道名只能是 1-32 位字母、数字、- 或 _');
                  return;
                }
                if (const [
                  'direct',
                  'proxy',
                  'block',
                  'reject',
                  'smart',
                ].contains(name)) {
                  setLocal(() => error = '这个名字是规则已有的走向，换一个');
                  return;
                }
                if (s.lanes.containsKey(name)) {
                  setLocal(() => error = '已有同名通道');
                  return;
                }
                if (isAutoLaneName(name)) {
                  setLocal(() => error = 'nd_ 开头的名字留给规则里直接选节点生成的通道');
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await s.setLane(nameCtrl.text.trim().toLowerCase(), node);
    }
    nameCtrl.dispose();
  }

  Future<void> _pickNode(BuildContext context, String lane) async {
    final s = AppState.instance;
    final cur = s.lanes[lane] ?? '';
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Text(
                '把通道设到哪个节点',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
            for (final n in s.nodes)
              ListTile(
                title: Text(n.name),
                subtitle: Text(
                  n.server,
                  style: const TextStyle(fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: cur == n.name
                    ? Icon(Icons.check, color: YamabikoColors.green, size: 20)
                    : null,
                onTap: () => Navigator.of(ctx).pop(n.name),
              ),
          ],
        ),
      ),
    );
    if (picked == null || picked == cur) return;
    final err = await s.moveLane(lane, picked);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(err.isEmpty ? '通道 $lane 已切到 $picked' : '切换失败：$err'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LiveBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final s = AppState.instance;
        final live = {for (final l in s.lanesLive) l.name: l};
        final own = s.lanes.keys.toList()..sort();
        // Lanes generated for rules that target a node directly are shown
        // read-only: they follow the rule and the node list, not this tab.
        final all = s.allLanes;
        final auto = [
          for (final k in all.keys)
            if (!s.lanes.containsKey(k) && isAutoLaneName(k)) k,
        ]..sort((a, b) => (all[a] ?? '').compareTo(all[b] ?? ''));
        return ListView(
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 2, 22, 8),
              child: Text(
                '通道（lanes）给一组规则指定单独出口：规则走到某条通道时，走通道设定的节点，其余照旧走当前节点。在规则里直接选节点会自动生成「节点出口」，无需手工新建。开着通道时不启用端口跳跃。',
                style: TextStyle(
                  fontSize: 12,
                  color: YamabikoColors.muted(context),
                  height: 1.45,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '自建通道（${own.length}）',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: YamabikoColors.muted(context),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _addLane(context),
                    child: const Text('新建通道'),
                  ),
                ],
              ),
            ),
            if (own.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 2, 22, 0),
                child: Text(
                  '还没有自建通道。一般直接在上方「规则」里选节点即可。',
                  style: TextStyle(
                    fontSize: 12,
                    color: YamabikoColors.muted(context),
                  ),
                ),
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  children: [
                    for (var i = 0; i < own.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 16, endIndent: 16),
                      _LaneRow(
                        lane: own[i],
                        node: s.lanes[own[i]] ?? '',
                        live: live[own[i]],
                        onTap: () => _pickNode(context, own[i]),
                        onDelete: () => s.removeLane(own[i]),
                      ),
                    ],
                  ],
                ),
              ),
            if (auto.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 14, 12, 4),
                child: Text(
                  '节点出口（自动 · ${auto.length}）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: YamabikoColors.muted(context),
                  ),
                ),
              ),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  children: [
                    for (var i = 0; i < auto.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 16, endIndent: 16),
                      _LaneRow(
                        lane: auto[i],
                        node: all[auto[i]] ?? '',
                        live: live[auto[i]],
                        auto: true,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _LaneRow extends StatelessWidget {
  final String lane;
  final String node;
  final LaneView? live;
  final bool auto;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  const _LaneRow({
    required this.lane,
    required this.node,
    required this.live,
    this.auto = false,
    this.onTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final l = live;
    final String status;
    if (l == null) {
      status = '未运行';
    } else if (l.problem.isNotEmpty) {
      status = l.problem;
    } else if (l.closed) {
      status = '关闭';
    } else if (l.starting) {
      status = '正在连接…';
    } else {
      final parts = <String>[
        if (l.rttMs > 0) '${l.rttMs} ms',
        if (l.loss > 0) '丢包 ${(l.loss * 100).toStringAsFixed(1)}%',
        '连接 ${l.connections}',
      ];
      status = parts.join(' · ');
    }
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      onTap: onTap,
      title: auto
          ? Row(
              children: [
                Icon(
                  Icons.alt_route,
                  size: 15,
                  color: YamabikoColors.muted(context),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    node,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                const FeatureTag('自动'),
              ],
            )
          : Row(
              children: [
                Text(
                  lane,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.arrow_forward,
                  size: 14,
                  color: YamabikoColors.muted(context),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    node,
                    style: const TextStyle(fontSize: 14),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
      subtitle: Text(
        status,
        style: TextStyle(
          fontSize: 12,
          color: l != null && l.problem.isNotEmpty
              ? YamabikoColors.red
              : YamabikoColors.muted(context),
        ),
      ),
      trailing: onDelete == null
          ? null
          : IconButton(
              tooltip: '删除通道',
              icon: Icon(
                Icons.close,
                size: 18,
                color: YamabikoColors.muted(context),
              ),
              onPressed: onDelete,
            ),
    );
  }
}

// ------------------------------------------------------------ 连接 (connections)

class _ConnectionsView extends StatefulWidget {
  const _ConnectionsView();

  @override
  State<_ConnectionsView> createState() => _ConnectionsViewState();
}

class _ConnectionsViewState extends State<_ConnectionsView> {
  final TextEditingController _find = TextEditingController();

  @override
  void initState() {
    super.initState();
    AppState.instance.watchFlows = true;
  }

  @override
  void dispose() {
    AppState.instance.watchFlows = false;
    _find.dispose();
    super.dispose();
  }

  static String _bytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    if (n < 1024 * 1024 * 1024) {
      return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    return LiveBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final s = AppState.instance;
        final want = _find.text.trim().toLowerCase();
        final shown = want.isEmpty
            ? s.flows
            : s.flows
                  .where(
                    (f) =>
                        '${f.app} ${f.proto} ${f.local} ${f.remote} ${f.host}'
                            .toLowerCase()
                            .contains(want),
                  )
                  .toList();
        return ListView(
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            if (!s.isConnected)
              Padding(
                padding: EdgeInsets.fromLTRB(22, 2, 22, 0),
                child: Text(
                  '连接后这里显示实时连接：哪个应用、到什么地址、走隧道还是直连、用了多少。',
                  style: TextStyle(
                    fontSize: 12,
                    color: YamabikoColors.muted(context),
                    height: 1.45,
                  ),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                child: AppCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: TextField(
                    controller: _find,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      prefixIcon: const Icon(Icons.search, size: 18),
                      prefixIconConstraints: const BoxConstraints(minWidth: 30),
                      hintText: '按应用或地址筛选（${s.flows.length} 条连接）',
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
                  child: Text(
                    s.flows.isEmpty ? '还没有可见的连接。' : '没有匹配的连接。',
                    style: TextStyle(
                      fontSize: 12,
                      color: YamabikoColors.muted(context),
                    ),
                  ),
                )
              else
                AppCard(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    children: [
                      for (var i = 0; i < shown.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 1, indent: 14, endIndent: 14),
                        _FlowRow(flow: shown[i]),
                      ],
                    ],
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

class _FlowRow extends StatelessWidget {
  final FlowRow flow;
  const _FlowRow({required this.flow});

  @override
  Widget build(BuildContext context) {
    final dst = flow.host.isNotEmpty ? flow.host : flow.remote;
    final proxy = flow.route != 'direct';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 34,
            child: Text(
              flow.proto.toUpperCase(),
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: YamabikoColors.muted(context),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        flow.app.isEmpty ? '—' : flow.app,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    FeatureTag(proxy ? '隧道' : '直连', green: !proxy),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  dst,
                  style: TextStyle(
                    fontSize: 11,
                    color: YamabikoColors.muted(context),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '↓ ${_ConnectionsViewState._bytes(flow.down)}',
                style: TextStyle(
                  fontSize: 11,
                  color: YamabikoColors.muted(context),
                ),
              ),
              Text(
                '↑ ${_ConnectionsViewState._bytes(flow.up)}',
                style: TextStyle(
                  fontSize: 11,
                  color: YamabikoColors.muted(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 4134 -> "4,134".
String _comma(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
