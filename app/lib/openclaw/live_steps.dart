import 'dart:convert';

import 'package:flutter/material.dart';

import '../ui/chat/render/long_text.dart';
import '../ui/chat/widgets/stream_row.dart';
import '../ui/chat/widgets/thinking_pill.dart';
import '../ui/common/tool_glyph.dart';
import 'controller.dart';

/// The running turn's process, in arrival order: live thinking (three-line
/// rolling window, collapsed once finished) and one row per tool call.
class GatewayLiveSteps extends StatelessWidget {
  const GatewayLiveSteps({super.key, required this.steps, required this.running});
  final List<LiveStep> steps;

  /// Whether the run that owns these steps is still producing output.
  final bool Function(String runId) running;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in _groups(steps))
            if (group.first.kind == LiveStepKind.thinking)
              if (group.first.text.trim().isNotEmpty)
                Padding(
                  key: ValueKey('live-${group.first.runId}-${group.first.id}'),
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: ThinkingPill(
                    reasoning: group.first.text,
                    active: !group.first.done,
                    streaming: running(group.first.runId),
                  ),
                )
              else
                const SizedBox.shrink()
            else
              GatewayLiveToolRow(key: ValueKey('live-${group.first.runId}-${group.first.id}'), steps: group),
        ],
      ),
    );
  }

  /// Consecutive tool calls with the same name and argument summary collapse
  /// into one row; thinking steps always stand alone.
  static List<List<LiveStep>> _groups(List<LiveStep> steps) {
    final out = <List<LiveStep>>[];
    String? lastKey;
    for (final step in steps) {
      final key = step.kind == LiveStepKind.tool ? GatewayLiveToolRow.groupKey(step.tool) : null;
      if (key != null && key == lastKey) {
        out.last.add(step);
      } else {
        out.add([step]);
      }
      lastKey = key;
    }
    return out;
  }
}

/// One compact live tool line: glyph, name, argument summary, status.
class GatewayLiveToolRow extends StatelessWidget {
  const GatewayLiveToolRow({super.key, required this.steps});

  /// One call, or a run of identical consecutive calls shown as "×N".
  final List<LiveStep> steps;

  static String groupKey(Map<String, dynamic> tool) =>
      '${shortName('${tool['name'] ?? tool['title'] ?? 'tool'}')}\u0000${summary(tool)}';

  static String summary(Map<String, dynamic> tool) {
    final args = tool['args'] ?? tool['input'] ?? tool['arguments'];
    if (args is Map) {
      for (final key in ['command', 'cmd', 'path', 'file_path', 'query', 'url', 'pattern', 'message', 'action']) {
        final v = args[key];
        if (v is String && v.trim().isNotEmpty) return v.trim().split('\n').first;
      }
      for (final v in args.values) {
        if (v is String && v.trim().isNotEmpty) return v.trim().split('\n').first;
      }
    } else if (args is String) {
      return args.trim().split('\n').first;
    }
    return '';
  }

  static String shortName(String name) {
    // mcp__openclaw__exec -> exec
    final parts = name.split('__');
    return parts.length >= 3 ? parts.sublist(2).join('__') : name;
  }

  @override
  Widget build(BuildContext context) {
    final tool = steps.first.tool;
    final name = shortName('${tool['name'] ?? tool['title'] ?? 'tool'}');
    final detail = summary(tool);
    final colors = Theme.of(context).colorScheme;
    final count = steps.length;
    final errors = steps.where((s) => s.done && s.error).length;
    final Widget status = steps.any((s) => !s.done)
        ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.6))
        : errors > 0
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (count > 1) Text('$errors', style: (StreamRow.detail(context) ?? const TextStyle()).copyWith(color: colors.error)),
              Icon(Icons.error_outline_rounded, size: 16, color: colors.error),
            ],
          )
        : Icon(Icons.check_rounded, size: 16, color: colors.onSurfaceVariant);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _details(context, name),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: StreamRow.minHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              ToolGlyph(name: name, size: 20),
              const SizedBox(width: 8),
              Text(name, style: StreamRow.label(context)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: StreamRow.detail(context)),
              ),
              if (count > 1) ...[
                const SizedBox(width: 6),
                Text('×$count', style: StreamRow.detail(context)),
              ],
              const SizedBox(width: 8),
              status,
            ],
          ),
        ),
      ),
    );
  }

  void _details(BuildContext context, String name) {
    final text = const JsonEncoder.withIndent('  ').convert(steps.length == 1 ? steps.first.tool : [for (final s in steps) s.tool]);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(steps.length > 1 ? '$name ×${steps.length}' : name, style: Theme.of(ctx).textTheme.titleSmall),
              const SizedBox(height: 12),
              LongTextWell(
                text: text,
                title: name,
                style: Theme.of(ctx).textTheme.bodySmall!,
                maxHeight: MediaQuery.sizeOf(ctx).height * .6,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
