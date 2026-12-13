import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../l10n/l10n.dart';
import '../ui/remote/host_switcher.dart';
import 'home.dart';
import 'host_catalog.dart';
import 'controller.dart';
import 'notification_host.dart';
import 'notifications.dart';
import '../ui/theme/theme.dart';

Uri? pocketOrigin(String input) {
  final text = input.trim();
  if (!RegExp(r'^https://[^\s/?#@\\%]+/?$', caseSensitive: false).hasMatch(text)) return null;
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || uri.port < 1 || uri.port > 65535) return null;
  return uri.replace(path: '/');
}

class BackendHome extends ConsumerStatefulWidget {
  const BackendHome({super.key, required this.onLanguage, this.catalog});
  final GatewayHostCatalog? catalog;
  final VoidCallback onLanguage;
  @override
  ConsumerState<BackendHome> createState() => _BackendHomeState();
}

class _BackendHomeState extends ConsumerState<BackendHome> {
  late final catalog = widget.catalog ?? GatewayHostCatalog();
  final clawKeys = <String, GlobalKey<ClawHomeState>>{};
  static const _pocketUrlKey = 'dsh.pocket.url';
  String _pocketAddress = 'https://pc.response.run:8443/';
  final owners = <String, ClawController>{};
  String? catalogError;
  @override
  void initState() {
    super.initState();
    catalog.addListener(update);
    SharedPreferences.getInstance().then((prefs) {
      final saved = pocketOrigin(prefs.getString(_pocketUrlKey) ?? '');
      if (mounted && saved != null) _pocketAddress = saved.toString();
    });
    catalog.load().catchError((Object _) {
      if (mounted) setState(() => catalogError = context.l10n.ocHostLoadFailed);
    });
  }

  bool _updateQueued = false;
  void update() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_updateQueued) return;
      _updateQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateQueued = false;
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    catalog.removeListener(update);
    catalog.dispose();
    super.dispose();
  }

  Future<void> openPocket() async {
    var input = _pocketAddress;
    final address = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(context.l10n.ocPocketTitle),
        content: TextFormField(
          initialValue: input,
          onChanged: (value) => input = value,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(context.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, input), child: Text(context.l10n.commonContinue)),
        ],
      ),
    );
    if (address == null || !mounted) return;
    final uri = pocketOrigin(address);
    if (uri == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.ocPocketHttpsOnly)));
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pocketUrlKey, uri.toString());
    if (!mounted) return;
    setState(() => _pocketAddress = uri.toString());
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PocketChatPage(url: uri)));
  }

  Future<void> addGateway(BuildContext page) async {
    final controller = catalog.add();
    final id = controller.profileId!;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !page.mounted) return;
    await clawKeys[id]?.currentState?.settings(from: page);
    if (!mounted) return;
    if (controller.address.isEmpty) {
      await catalog.discardEmpty(id);
    } else {
      await catalog.pick(id);
    }
  }

  Future<void> openNotice(CoveNotificationTarget target) async {
    if (!mounted || target.host == 'settings' || target.backend != 'openclaw') return;
    if (!catalog.loaded) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !catalog.loaded) return;
    }
    final owner = catalog.controllers[target.host];
    if (owner == null) return;
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
    await catalog.pick(target.host);
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (target.session.isNotEmpty) await owner.guard(() => owner.select(target.session));
  }

  @override
  Widget build(BuildContext context) {
    if (!catalog.loaded) {
      return AppBackdrop(
        child: Center(child: catalogError == null ? const CircularProgressIndicator() : Text(catalogError!)),
      );
    }
    clawKeys.removeWhere((id, _) => !catalog.controllers.containsKey(id));
    owners.removeWhere((id, _) => !catalog.controllers.containsKey(id));
    for (final id in catalog.controllers.keys) {
      if (!identical(owners[id], catalog.controllers[id])) {
        owners[id] = catalog.controllers[id]!;
        clawKeys[id] = GlobalKey<ClawHomeState>();
      }
    }
    final ids = catalog.controllers.keys.toList();
    final directory = GatewayHostEntry(
      name: () => Uri.tryParse(catalog.controllers[catalog.selected]?.address ?? '')?.host ?? 'Gateway',
      active: true,
      configured: () => catalog.controllers.values.any((c) => c.address.isNotEmpty),
      profiles: () => [
        for (final id in catalog.controllers.keys)
          if (catalog.controllers[id]!.address.isNotEmpty)
            GatewayHostEntry(
              id: id,
              name: () => Uri.tryParse(catalog.controllers[id]?.address ?? '')?.host ?? 'Gateway',
              active: catalog.selected == id,
              onPick: () => catalog.pick(id),
              onRemotePick: openPocket,
              openPocket: openPocket,
              configured: () => catalog.controllers[id]?.address.isNotEmpty == true,
              onRemove: () => catalog.remove(id),
              onConfigure: () => clawKeys[id]?.currentState?.settings(),
              configureInPlace: (page) async => clawKeys[id]?.currentState?.settings(from: page),
            ),
      ],
      changes: catalog,
      addHost: addGateway,
      onPick: () => FocusManager.instance.primaryFocus?.unfocus(),
      onConfigure: () => clawKeys[catalog.selected]?.currentState?.settings(),
      onRemotePick: openPocket,
      openPocket: openPocket,
    );
    return ProviderScope(
      overrides: [gatewayHostEntryProvider.overrideWithValue(directory)],
      child: CoveNotificationHost(
        catalog: catalog,
        onTap: openNotice,
        child: IndexedStack(
          index: ids.indexOf(catalog.selected),
          children: [
            for (final id in ids)
              ClawHome(
                key: clawKeys[id],
                controller: catalog.controllers[id],
                ownsController: false,
                onLanguage: widget.onLanguage,
              ),
          ],
        ),
      ),
    );
  }
}

class PocketChatPage extends StatefulWidget {
  const PocketChatPage({super.key, required this.url});
  final Uri url;

  @override
  State<PocketChatPage> createState() => _PocketChatPageState();
}

class _PocketChatPageState extends State<PocketChatPage> {
  late final WebViewController controller;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    controller = WebViewController();
    start();
  }

  Future<void> start() async {
    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final target = Uri.tryParse(request.url);
            return target != null &&
                    target.scheme == 'https' &&
                    target.host == widget.url.host &&
                    target.port == widget.url.port &&
                    target.userInfo.isEmpty
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true && error.errorCode != -999) setState(() => failed = true);
          },
          onPageStarted: (_) {
            if (mounted && failed) setState(() => failed = false);
          },
        ),
      );
      if (mounted) await controller.loadRequest(widget.url);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.ocPocketTitle),
          Text(widget.url.authority, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
      actions: [IconButton(tooltip: context.l10n.commonRetry, icon: const Icon(Icons.refresh), onPressed: start)],
    ),
    body: SafeArea(
      child: failed
          ? Center(
              child: FilledButton(onPressed: start, child: Text(context.l10n.commonRetry)),
            )
          : WebViewWidget(controller: controller),
    ),
  );
}
