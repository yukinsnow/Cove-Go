import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../ui/chat/chat_rows.dart' show toolGroupThreshold;
import '../ui/chat/widgets/thinking_pill.dart';
import '../ui/chat/widgets/tool_row.dart';
import 'controller.dart';

/// The running turn's process, rendered with the same widgets DSH uses for a
/// DeepSeek turn: a [ThinkingPill] per reasoning segment and [ToolRow]s for
/// tool calls, with ≥ [toolGroupThreshold] consecutive calls folded into one
/// [ToolGroup] summary line ("执行 2 条命令 · 读了 3 个文件").
class GatewayLiveSteps extends StatelessWidget {
  const GatewayLiveSteps({super.key, required this.steps, required this.running});
  final List<LiveStep> steps;

  /// Whether the run that owns these steps is still producing output.
  final bool Function(String runId) running;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    var run = <ToolChatItem>[];
    void flush({bool live = false}) {
      children.addAll(gatewayToolRows(run, live: live));
      run = [];
    }

    for (final step in steps) {
      if (step.kind == LiveStepKind.tool) {
        run.add(liveToolItem(step, running(step.runId)));
        continue;
      }
      flush();
      if (step.text.trim().isEmpty) continue;
      children.add(
        Padding(
          key: ValueKey('live-${step.runId}-${step.id}'),
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: ThinkingPill(reasoning: step.text, active: !step.done, streaming: running(step.runId)),
        ),
      );
    }
    flush(live: true);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

Future<void> _noApproval(ApprovalRequest request, ApprovalDecision decision) async {}

/// DSH's grouping rule for one consecutive run of tool calls.
List<Widget> gatewayToolRows(List<ToolChatItem> run, {bool live = false}) {
  if (run.isEmpty) return const [];
  if (run.length >= toolGroupThreshold) {
    return [
      ToolGroup(key: ValueKey('group-${run.first.key}'), tools: List.of(run), live: live, onRespond: _noApproval),
    ];
  }
  return [for (final t in run) ToolRow(key: ValueKey(t.key), item: t, onRespond: _noApproval)];
}

/// mcp__openclaw__exec -> exec, so DSH's tool kinds and glyphs apply.
String gatewayToolName(Object? name) {
  final s = '${name ?? 'tool'}';
  final parts = s.split('__');
  return parts.length >= 3 ? parts.sublist(2).join('__') : s;
}

String _json(Object? v) => switch (v) {
  null => '{}',
  final String s => s,
  _ => jsonEncode(v),
};

String _resultText(Object? v) {
  if (v == null) return '';
  if (v is String) return v;
  if (v is Map && v['content'] is List) return _resultText(v['content']);
  if (v is List) {
    final texts = [
      for (final b in v)
        if (b is Map && b['text'] is String) b['text'] as String else if (b is String) b,
    ];
    if (texts.isNotEmpty) return texts.join('\n');
  }
  return const JsonEncoder.withIndent('  ').convert(v);
}

ToolChatItem gatewayToolItem({
  required String callId,
  required Object? name,
  required Object? args,
  Object? result,
  required bool done,
  required bool error,
  bool runLive = true,
}) {
  final shortName = gatewayToolName(name);
  final text = _resultText(result);
  final status = !done
      ? (runLive ? ToolStatus.running : ToolStatus.cancelled)
      : error
      ? ToolStatus.failed
      : ToolStatus.succeeded;
  return ToolChatItem(
    callId: callId,
    name: shortName,
    arguments: _json(args),
    status: status,
    resultParts: text.isEmpty ? const [] : [TextPart(text)],
    failure: status == ToolStatus.failed ? ToolFailure(shortName, 'error', text.isEmpty ? null : text.split('\n').first) : null,
  );
}

ToolChatItem liveToolItem(LiveStep step, bool runLive) {
  final t = step.tool;
  return gatewayToolItem(
    callId: '${step.runId}:${step.id}',
    name: t['name'] ?? t['title'],
    args: t['args'] ?? t['input'] ?? t['arguments'],
    result: t['result'] ?? t['partialResult'] ?? t['output'],
    done: step.done,
    error: step.error,
    runLive: runLive,
  );
}
