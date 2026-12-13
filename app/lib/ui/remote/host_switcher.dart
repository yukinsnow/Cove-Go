import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/local_footprint.dart';
import '../../runtime/runtime_state.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_chip.dart';
import '../onboarding/local_install.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'host_key_dialog.dart';
import 'host_status.dart';

/// Optional Gateway entry in the same remote-host picker. Protocol state stays isolated.
class GatewayHostEntry {
  const GatewayHostEntry({
    required this.onRemotePick,
    required this.openPocket,
    this.name = _emptyGatewayName,
    this.active = false,
    this.configured,
    this.configureInPlace,
    this.onRemove,
    this.openConsole,
    this.id = 'legacy',
    this.profiles,
    this.changes,
    this.addHost,
    this.addSshHost,
    this.onPick = _emptyGatewayAction,
    this.onConfigure = _emptyGatewayAction,
  });
  static String _emptyGatewayName() => 'Gateway';
  static void _emptyGatewayAction() {}
  final String id;
  final List<GatewayHostEntry> Function()? profiles;
  final Listenable? changes;
  final Future<void> Function(BuildContext)? addHost, addSshHost;
  List<GatewayHostEntry> get hosts => profiles?.call() ?? (hasHost ? [this] : []);
  final String Function() name;
  final bool active;
  final VoidCallback onRemotePick, openPocket;
  final VoidCallback onPick, onConfigure;
  final bool Function()? configured;
  final Future<void> Function(BuildContext)? configureInPlace;
  final Future<void> Function()? onRemove;
  final void Function(BuildContext)? openConsole;
  bool get hasHost => configured?.call() ?? true;
}

final gatewayHostEntryProvider = Provider<GatewayHostEntry?>((ref) => null);

/// Drawer-header chip: `● 本机 · 运行中 ⌄` / `● 电脑 · 已连接 ⌄`. Opens the
/// host sheet.
class HostChip extends ConsumerWidget {
  const HostChip({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? (host.isLocal ? l10n.commonThisPhone : l10n.commonRemoteHost);
    final view = watchHostStatus(ref, host);
    return Semantics(
      button: true,
      onTap: onTap,
      label: l10n.remoteHostSwitcherSemantics(name, view.label),
      child: ExcludeSemantics(
        child: GlassSurface(
          tier: GlassTier.pill,
          stadium: true,
          onTap: onTap,
          padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedStatusDot(tone: view.tone, size: 7),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  '$name · ${view.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ),
              const SizedBox(width: 2),
              Icon(AppIcons.dropdown, size: 16, color: DshColors.of(context).textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// "切换主机": 本机, saved SSH hosts and the DSH Remote account's hosts, each
/// with its state; picking one makes it active. [onManage] opens the remote
/// page.
Future<void> showHostSheet(BuildContext context, {required VoidCallback onManage}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final gateway = container.read(gatewayHostEntryProvider);
  if (gateway == null) unawaited(container.read(hostsProvider.notifier).ready);
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => ProviderScope(
      overrides: [gatewayHostEntryProvider.overrideWithValue(gateway)],
      child: HostSheet(onManage: onManage),
    ),
  );
}

class HostSheet extends ConsumerWidget {
  const HostSheet({super.key, required this.onManage});

  final VoidCallback onManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final gateway = ref.watch(gatewayHostEntryProvider);
    final active = gateway == null ? ref.watch(activeHostProvider) : null;
    final ssh = gateway == null
        ? ref.watch(hostsProvider.select((s) => s.ssh.where((h) => !h.gatewayOnly).toList()))
        : const <SshHostConfig>[];
    final account = gateway == null ? ref.watch(relayAccountProvider).value : null;
    final relayHosts = account?.signedIn == true ? account!.hosts : const <RelayHost>[];
    final manage = gateway != null || ssh.isNotEmpty || relayHosts.isNotEmpty;

    Future<void> pick(HostRef host) async {
      if (host == active) {
        Navigator.of(context).pop();
        return;
      }
      final navigator = Navigator.of(context);
      final ok = await activateHost(context, ref, host);
      if (ok && navigator.mounted) navigator.pop();
    }

    // 本机 without its runtime: the row installs it, and switches to it once
    // installed (leaving the install page keeps the current host).
    final localMissing = gateway == null && ref.watch(localRuntimeProvider.select((s) => s.status.runtimeMissing));
    void installLocal() {
      final navigator = Navigator.of(context);
      navigator.pop();
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const LocalInstallPage(useWhenDone: true))));
    }

    return ListenableBuilder(
      listenable: gateway?.changes ?? const AlwaysStoppedAnimation(0),
      builder: (context, _) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetTitleBar(l10n.remoteSwitchHost),
                SheetGroup(
                  margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                  children: [
                    if (gateway?.openPocket case final openPocket?)
                      SettingsTile(
                        key: const ValueKey('dsh-pocket-entry'),
                        icon: AppIcons.remoteHost,
                        tinted: false,
                        title: l10n.ocPocketTitle,
                        subtitle: 'DSH Pocket · HTTPS',
                        onTap: () {
                          Navigator.of(context).pop();
                          openPocket();
                        },
                      ),
                    if (gateway != null)
                      for (final profile in gateway.hosts)
                        SettingsTile(
                          key: ValueKey('gateway-host-row-${profile.id}'),
                          icon: AppIcons.remoteHost,
                          tinted: false,
                          title: profile.name(),
                          subtitle: 'Gateway',
                          trailing: profile.active ? Icon(AppIcons.selected) : null,
                          onTap: () {
                            Navigator.of(context).pop();
                            profile.onPick();
                          },
                        ),

                    if (gateway == null && defaultTargetPlatform != TargetPlatform.iOS)
                      _HostRow(
                        host: HostRef.local,
                        title: l10n.commonThisPhone,
                        subtitle: l10n.remoteThisPhoneDsh,
                        active: active == HostRef.local,
                        onTap: localMissing ? installLocal : () => pick(HostRef.local),
                      ),
                    for (final h in ssh)
                      _HostRow(
                        host: HostRef.ssh(h.id),
                        title: h.name,
                        subtitle: 'SSH · ${h.address}',
                        active: active == HostRef.ssh(h.id),
                        onTap: () => pick(HostRef.ssh(h.id)),
                      ),
                    for (final h in relayHosts)
                      _HostRow(
                        host: HostRef.relay(h.id, name: h.name),
                        title: h.name,
                        subtitle: h.platform == null
                            ? l10n.remoteRemoteLabel
                            : l10n.remoteRemotePlatform(RelayHost.platformLabel(h.platform!)),
                        active: active == HostRef.relay(h.id),
                        relay: h,
                        onTap: () => pick(HostRef.relay(h.id, name: h.name)),
                      ),
                  ],
                ),
                if (relayHosts.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 8, 0, SheetTitleBar.inset + 8, 12),
                    child: Text(
                      l10n.remoteRelaySwitchWarning,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                    ),
                  ),
                SheetGroup(
                  margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                  children: [
                    SettingsTile(
                      icon: manage ? AppIcons.configure : AppIcons.add,
                      tinted: false,
                      title: manage ? l10n.remoteManageHosts : l10n.remoteConnectComputer,
                      subtitle: manage ? null : l10n.remoteConnectionMethods,
                      onTap: () {
                        Navigator.of(context).pop();
                        onManage();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HostRow extends ConsumerWidget {
  const _HostRow({
    required this.host,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.onTap,
    this.relay,
  });

  final HostRef host;
  final String title;
  final String subtitle;
  final bool active;
  final VoidCallback onTap;
  final RelayHost? relay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // Live state for 本机 and the active remote host; presence for relay
    // hosts; nothing for idle SSH hosts (connecting just to show a dot
    // would cost a login).
    final HostStatusView? view = host.isLocal || active
        ? watchHostStatus(ref, host)
        : relay != null
        ? HostStatusView.ofRelayHost(relay!)
        : null;
    return Semantics(
      key: ValueKey('host-row-${host.kind.name}-${host.id}'),
      selected: active,
      inMutuallyExclusiveGroup: true,
      child: SettingsTile(
        icon: hostKindIcon(host.kind),
        tinted: false,
        title: title,
        subtitle: subtitle,
        onTap: onTap,
        value: view == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedStatusDot(tone: view.tone, size: 7),
                  const SizedBox(width: 6),
                  Text(view.label),
                ],
              ),
        trailing: active ? Icon(AppIcons.selected, size: 20, color: scheme.primary) : const SizedBox(width: 20),
      ),
    );
  }
}
