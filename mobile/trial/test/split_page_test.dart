import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yamabiko_trial/app_state.dart';
import 'package:yamabiko_trial/models.dart';
import 'package:yamabiko_trial/pages/split_page.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final s = AppState.instance;
    s.nodes = [
      const NodeConfig(
        name: '东京 01',
        server: '203.0.113.7:15300',
        password: 'q',
      ),
    ];
    s.nameRules = [];
    s.lanes = {};
    s.namesReport = null;
  });

  testWidgets('分流 tab page adds a rule that targets a node directly', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SplitPage(embedded: true))),
    );
    await tester.pump();

    // It is a tab: PageHeader and segments, no AppBar with a back button.
    expect(find.text('分流'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('规则'), findsWidgets);
    expect(find.text('通道'), findsOneWidget);
    expect(find.text('连接'), findsOneWidget);

    await tester.tap(find.text('添加规则'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);

    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      'example.com',
    );
    // The second dropdown in the dialog is 走向: pick the node itself.
    final dropdowns = find.descendant(
      of: dialog,
      matching: find.byType(DropdownButtonFormField<String>),
    );
    expect(dropdowns, findsNWidgets(2));
    await tester.tap(dropdowns.at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('节点 东京 01').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final s = AppState.instance;
    expect(s.nameRules, hasLength(1));
    expect(s.nameRules.single.kind, 'suffix');
    expect(s.nameRules.single.value, 'example.com');
    expect(s.nameRules.single.verdict, nodeLaneName('东京 01'));
    expect(s.targetLabel(s.nameRules.single.verdict), '节点 东京 01');
    // The rule row says the node's name, not the generated lane's hash.
    expect(find.text('节点 东京 01'), findsOneWidget);

    // A second rule: an IP 段 rule with a bare address and 拦截 as its target.
    await tester.tap(find.text('添加规则'));
    await tester.pumpAndSettle();
    final dialog2 = find.byType(AlertDialog);
    final dropdowns2 = find.descendant(
      of: dialog2,
      matching: find.byType(DropdownButtonFormField<String>),
    );
    await tester.tap(dropdowns2.at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('IP 段 · IP-CIDR').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: dialog2, matching: find.byType(TextField)),
      '198.51.100.7',
    );
    await tester.tap(dropdowns2.at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拦截').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(s.nameRules, hasLength(2));
    expect(s.nameRules.last.kind, 'cidr');
    expect(s.nameRules.last.value, '198.51.100.7/32');
    expect(s.nameRules.last.verdict, 'block');
    expect(find.text('IP 段'), findsOneWidget);
    expect(find.text('拦截'), findsOneWidget);

    // 通道 shows the generated exit read-only under 节点出口（自动）.
    await tester.tap(find.text('通道'));
    await tester.pumpAndSettle();
    expect(find.text('节点出口（自动 · 1）'), findsOneWidget);
    expect(find.text('东京 01'), findsOneWidget);
  });
}