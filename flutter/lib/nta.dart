// NTA modifications (see NTA-MODIFICATIONS.md): small UI helpers for the NTA apps.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter_hbb/main.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:get/get.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:url_launcher/url_launcher.dart';

/// The app's name for people ("NTA Remote Host"); empty on a stock RustDesk build.
String ntaDisplayName() => bind.mainGetHardOption(key: 'nta-display-name');

/// The computer's name: the one set in NTA Remote when there is one (sent by the manager),
/// otherwise the Windows computer name.
String ntaComputerName() {
  final managed = bind.mainGetOptionSync(key: 'nta-name').trim();
  if (managed.isNotEmpty) return managed;
  try {
    final info = jsonDecode(bind.mainGetLoginDeviceInfo());
    return (info['name'] ?? '').toString();
  } catch (_) {
    return '';
  }
}

/// The computer's name, shown above its ID on the NTA apps that accept connections.
Widget buildNtaComputerName(BuildContext context) {
  final name = ntaDisplayName().isEmpty ? '' : ntaComputerName();
  if (name.isEmpty) return const SizedBox.shrink();
  return Container(
    margin: const EdgeInsets.only(left: 20, right: 11, top: 12),
    child: Row(
      children: [
        Container(width: 2, height: 46, color: MyTheme.accent),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  translate('Computer name'),
                  style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.color
                          ?.withOpacity(0.5)),
                ),
                SelectableText(
                  name,
                  maxLines: 1,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}


/// The stored unattended password for [id] from the NTA Remote manager, so a host opened from
/// Recent, the device list or the ID box connects like one opened from its address book.
/// Empty when not signed in, not allowed, or not an NTA build.
Future<String> ntaLookupPassword(String id) async {
  if (ntaDisplayName().isEmpty) return '';
  if (bind.mainGetLocalOption(key: 'access_token').isEmpty) return '';
  try {
    final api = await bind.mainGetApiServer();
    final uri = Uri.parse('$api/api/nta/peer-password')
        .replace(queryParameters: {'id': id});
    final resp = await http
        .get(uri, headers: getHttpHeaders())
        .timeout(const Duration(seconds: 6));
    if (resp.statusCode != 200) return '';
    final body = jsonDecode(resp.body);
    return body is Map ? (body['password'] ?? '').toString() : '';
  } catch (_) {
    return '';
  }
}

/// NTA: whether the Mac setup card must still show: Input Monitoring is not allowed yet, or it
/// was allowed while this run of the app was open (macOS applies it only after a restart).
bool? _ntaInputMonitoringAtLaunch;
bool ntaMacSetupPending() {
  final now = bind.mainIsCanInputMonitoring(prompt: false);
  _ntaInputMonitoringAtLaunch ??= now;
  return !now || !_ntaInputMonitoringAtLaunch!;
}

/// NTA: guided Mac setup for NTA Remote Viewer, one step at a time, each ticked only when it is
/// really done: 1 clear the entry an earlier build left (an ad-hoc signed build is a new app to
/// macOS), 2 switch on Input Monitoring (checked live), 3 microphone for voice calls (optional),
/// 4 restart, offered once 1 and 2 are done.
Future<void> ntaShowMacSetup(BuildContext context) async {
  const bundleId = 'com.ntechassoc.remote.viewer';
  const paneKeys = 'x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent';
  const paneMic = 'x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone';
  Future<bool> micOk() async {
    try {
      return (await osxCanRecordAudio()) == PermissionAuthorizeType.authorized;
    } catch (_) {
      return false;
    }
  }

  bool cleared = false;
  bool keyboard = bind.mainIsCanInputMonitoring(prompt: false);
  bool mic = await micOk();
  bool micSkipped = false;
  Timer? poll;
  await showDialog(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
      poll ??= Timer.periodic(const Duration(seconds: 1), (_) async {
        final k = bind.mainIsCanInputMonitoring(prompt: false);
        final m = await micOk();
        if (k != keyboard || m != mic) {
          keyboard = k;
          mic = m;
          if (ctx.mounted) setState(() {});
        }
      });
      Widget step(int n, String title, String text, bool done, bool enabled, List<Widget> actions) => Opacity(
            opacity: enabled || done ? 1 : 0.45,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                done
                    ? const Icon(Icons.check_circle, color: Colors.green, size: 24)
                    : CircleAvatar(radius: 12, child: Text('$n', style: const TextStyle(fontSize: 12))),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text(text, style: const TextStyle(fontSize: 12)),
                  if (!done && enabled) Wrap(spacing: 8, children: actions),
                ])),
              ]),
            ),
          );
      final ready = cleared && keyboard;
      return AlertDialog(
        title: const Text('Set up NTA Remote Viewer on this Mac'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            step(1, 'Clear old permission entries',
                'Removes the keyboard and microphone entries an earlier build of the Viewer left behind.',
                cleared, true, [
              TextButton(
                  onPressed: () async {
                    for (final service in ['ListenEvent', 'Microphone']) {
                      await Process.run('tccutil', ['reset', service, bundleId]);
                    }
                    keyboard = bind.mainIsCanInputMonitoring(prompt: false);
                    mic = await micOk();
                    setState(() => cleared = true);
                  },
                  child: const Text('Clear')),
            ]),
            step(2, 'Allow Input Monitoring',
                'Click Open settings, switch on NTA-Remote-Viewer (add it with + if it is not listed), '
                    'then come back here. This ticks by itself once macOS has allowed it.',
                cleared && keyboard, cleared, [
              TextButton(
                  onPressed: () {
                    bind.mainIsCanInputMonitoring(prompt: true);
                    launchUrl(Uri.parse(paneKeys));
                  },
                  child: const Text('Open settings')),
            ]),
            step(3, 'Allow the microphone (optional)', 'Only needed for voice calls.', mic || micSkipped, cleared, [
              TextButton(
                  onPressed: () async {
                    try {
                      await osxRequestAudio();
                    } catch (_) {}
                    launchUrl(Uri.parse(paneMic));
                  },
                  child: const Text('Allow')),
              TextButton(onPressed: () => setState(() => micSkipped = true), child: const Text('Skip')),
            ]),
            step(4, 'Restart NTA Remote Viewer', 'macOS applies the keyboard permission only after a restart.', false,
                ready, [
              ElevatedButton(onPressed: ntaRelaunch, child: const Text('Restart now')),
            ]),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Finish later')),
        ],
      );
    }),
  );
  poll?.cancel();
}

/// Quit and reopen this app (macOS).
Future<void> ntaRelaunch() async {
  // .../NTA-Remote-Viewer.app/Contents/MacOS/<binary> -> the .app bundle
  final app = File(Platform.resolvedExecutable).parent.parent.parent.path;
  await Process.start('/bin/sh', ['-c', 'sleep 1; open -n "$app"'], mode: ProcessStartMode.detached);
  exit(0);
}

/// NTA: Viewer settings card for voice calls: which microphone and which speakers to use.
class NtaVoiceCallSettings extends StatefulWidget {
  const NtaVoiceCallSettings({super.key});
  @override
  State<NtaVoiceCallSettings> createState() => _NtaVoiceCallSettingsState();
}

class _NtaVoiceCallSettingsState extends State<NtaVoiceCallSettings> {
  static const _def = 'System default';
  List<String> inputs = [];
  List<String> outputs = [];
  String input = '';
  String output = '';
  bool micAllowed = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final i = (await bind.mainGetSoundInputs()).toList();
    final o = (await bind.mainGetSoundOutputs()).toList();
    final mic = !Platform.isMacOS ||
        (await osxCanRecordAudio()) == PermissionAuthorizeType.authorized;
    if (!mounted) return;
    setState(() {
      inputs = i;
      outputs = o;
      input = bind.mainGetLocalOption(key: 'nta-voice-input');
      output = bind.mainGetLocalOption(key: 'nta-audio-output');
      micAllowed = mic;
    });
  }

  Widget _pick(String label, List<String> items, String value, ValueChanged<String> onPick) {
    final all = [_def, ...items];
    final shown = value.isEmpty || !items.contains(value) ? _def : value;
    return Row(children: [
      SizedBox(width: 110, child: Text(label)),
      Expanded(
        child: DropdownButton<String>(
          isExpanded: true,
          value: shown,
          items: all.map((d) => DropdownMenuItem(value: d, child: Text(d, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) => onPick(v == null || v == _def ? '' : v),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Voice calls', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      _pick('Microphone', inputs, input, (v) async {
        await bind.mainSetLocalOption(key: 'nta-voice-input', value: v);
        setState(() => input = v);
      }),
      _pick('Speakers', outputs, output, (v) async {
        await bind.mainSetLocalOption(key: 'nta-audio-output', value: v);
        setState(() => output = v);
      }),
      if (!micAllowed)
        Row(children: [
          const Expanded(child: Text('This Mac has not allowed NTA Remote Viewer to use the microphone.')),
          TextButton(
              onPressed: () async {
                await osxRequestAudio();
                launchUrl(Uri.parse('x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone'));
                await _load();
              },
              child: const Text('Allow')),
        ]),
      const Text('Applies to the next call. Desktop sound from remote computers stays muted unless you unmute it in a session.',
          style: TextStyle(fontSize: 12)),
    ]).paddingSymmetric(horizontal: 20, vertical: 12);
  }
}

/// NTA: before a voice call on a Mac, make sure the microphone is allowed (macOS otherwise
/// records silence and the other side hears nothing).
Future<bool> ntaEnsureMicrophone() async {
  if (!Platform.isMacOS) return true;
  bool ok;
  try {
    if ((await osxCanRecordAudio()) == PermissionAuthorizeType.authorized) return true;
    ok = await osxRequestAudio();
  } catch (_) {
    return true; // the permission channel is not available in this window: let the call start
  }
  if (!ok) {
    showToast('Allow the microphone for NTA Remote Viewer in System Settings, then start the call again.');
    launchUrl(Uri.parse('x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone'));
  }
  return ok;
}


/// NTA: the Viewer connects through the relay by default (instant); see `default_relay` in nta.rs.
bool ntaDefaultRelay() =>
    bind.isOutgoingOnly() && bind.mainGetLocalOption(key: 'nta-direct-first') != 'Y';

/// NTA: Viewer setting for how connections are made.
class NtaConnectionSettings extends StatefulWidget {
  const NtaConnectionSettings({super.key});
  @override
  State<NtaConnectionSettings> createState() => _NtaConnectionSettingsState();
}

class _NtaConnectionSettingsState extends State<NtaConnectionSettings> {
  bool direct = bind.mainGetLocalOption(key: 'nta-direct-first') == 'Y';
  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Connections', style: Theme.of(context).textTheme.titleMedium),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: direct,
        title: const Text('Try a direct connection first'),
        subtitle: const Text(
            'Off (default): connect through the NTA Remote relay, which is instant. On: try a direct or local '
            'network connection first, which can be faster on the same network but takes a few seconds to set up. '
            'A computer\'s own "Always connect via relay" choice in its menu overrides this.',
            style: TextStyle(fontSize: 12)),
        onChanged: (v) async {
          await bind.mainSetLocalOption(key: 'nta-direct-first', value: v == true ? 'Y' : '');
          setState(() => direct = v == true);
        },
      ),
      if (Platform.isMacOS)
        TextButton.icon(
          onPressed: () => ntaShowMacSetup(context),
          icon: const Icon(Icons.verified_user_outlined, size: 18),
          label: const Text('Mac setup (keyboard and microphone permissions)'),
        ),
    ]).paddingSymmetric(horizontal: 20, vertical: 12);
  }
}


/// NTA: names and session state from NTA Remote, refreshed with the group list.
/// `ntaNames`: host ID -> the name set in NTA Remote. `ntaInSession`: host IDs someone is connected to.
final Map<String, String> ntaNames = {};
final RxSet<String> ntaInSession = <String>{}.obs;

/// NTA: host ID -> names of the people connected to it, where the signed-in person has Connect access.
final RxMap<String, List<String>> ntaConnected = <String, List<String>>{}.obs;

/// NTA: hosts the signed-in person may rename (Manage on the host's group; the manager decides).
final Set<String> ntaCanRename = {};
Timer? _ntaGroupRefresh;

/// Called after every group pull: keeps each host's local alias equal to its NTA Remote name, so
/// Recent, Favourites, tabs and window titles all show it, and records which hosts are in a session.
void ntaSyncFromGroup(List<dynamic> payloads, Future<void> Function() repull) {
  final busy = <String>{};
  final people = <String, List<String>>{};
  for (final p in payloads) {
    final id = p.id as String;
    final name = (p.info['device_name'] ?? '').toString().trim();
    if (name.isNotEmpty) {
      ntaNames[id] = name;
      if (bind.mainGetPeerOptionSync(id: id, key: 'alias') != name) {
        bind.mainSetPeerAlias(id: id, alias: name);
      }
    }
    if (p.info['nta_manage'] == true) {
      ntaCanRename.add(id);
    } else {
      ntaCanRename.remove(id);
    }
    final conns = p.info['nta_conns'];
    if (conns is num && conns > 0) busy.add(id);
    final connected = p.info['nta_connected'];
    if (connected is List && connected.isNotEmpty) {
      people[id] = connected.map((e) => e.toString()).toList();
    }
  }
  ntaInSession
    ..clear()
    ..addAll(busy);
  ntaConnected.assignAll(people);
  // keep "in a session" current while the Viewer is open
  if (_ntaGroupRefresh == null) {
    // first group list: refresh Recent and Favourites so they pick up names, OS and users
    bind.mainLoadRecentPeers();
    bind.mainLoadFavPeers();
  }
  _ntaGroupRefresh ??= Timer.periodic(const Duration(seconds: 15), (_) => repull());
}

/// NTA: chip on a host card with who is connected; a click lists them, with Disconnect.
Widget ntaSessionChip(String id) => Obx(() {
      if (!ntaInSession.contains(id)) return const SizedBox.shrink();
      final people = ntaConnected[id] ?? const <String>[];
      final label = people.isEmpty
          ? 'In session'
          : people.length == 1
              ? people.first
              : '${people.first} +${people.length - 1}';
      final chip = Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        constraints: const BoxConstraints(maxWidth: 110),
        decoration: BoxDecoration(color: const Color(0xFFB50937), borderRadius: BorderRadius.circular(8)),
        child: Text(label,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10)),
      );
      if (people.isEmpty) {
        return Tooltip(message: 'Someone is connected to this computer with NTA Remote', child: chip);
      }
      return Tooltip(
        message: 'Connected: ${people.join(', ')}',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => ntaSessionsDialog(id, gFFI.dialogManager),
            child: chip,
          ),
        ),
      );
    });

/// NTA: who is connected to [id] now, and Disconnect for those the signed-in person may end: anyone
/// with Manage access, otherwise only their own session. NTA Remote decides and records it.
void ntaSessionsDialog(String id, OverlayDialogManager dialogs) {
  final name = ntaNames[id] ?? bind.mainGetPeerOptionSync(id: id, key: 'alias');
  dialogs.show((setState, close, context) => CustomAlertDialog(
        title: Text('Connected to ${name.isEmpty ? id : name}'),
        content: NtaSessionList(id: id),
        actions: [dialogButton('Close', onPressed: close)],
        onCancel: close,
      ));
}

class NtaSessionList extends StatefulWidget {
  final String id;
  const NtaSessionList({super.key, required this.id});
  @override
  State<NtaSessionList> createState() => _NtaSessionListState();
}

class _NtaSessionListState extends State<NtaSessionList> {
  List<Map<String, dynamic>>? _people;
  String _error = '';
  int? _confirm; // the person whose Disconnect was pressed once
  bool _loading = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// The answer of NTA Remote; throws a message for people when there is none.
  Future<Map<String, dynamic>> _ask({Map<String, dynamic>? end}) async {
    final api = await bind.mainGetApiServer();
    final headers = getHttpHeaders()..['Content-Type'] = 'application/json';
    final http.Response resp;
    try {
      resp = await (end == null
              ? http.get(Uri.parse('$api/api/nta/sessions?id=${widget.id}'), headers: headers)
              : http.post(Uri.parse('$api/api/nta/sessions/end'), headers: headers, body: jsonEncode(end)))
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw 'NTA Remote could not be reached.';
    }
    Map<String, dynamic> body = {};
    try {
      body = Map<String, dynamic>.from(jsonDecode(utf8.decode(resp.bodyBytes)));
    } catch (_) {}
    if (resp.statusCode != 200) {
      final why = (body['error'] ?? '').toString();
      throw why.isEmpty ? 'NTA Remote answered with an error (${resp.statusCode}).' : why;
    }
    return body;
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final list = (await _ask())['sessions'];
      if (!mounted) return;
      setState(() {
        _people = [for (final p in (list is List ? list : const [])) Map<String, dynamic>.from(p)];
        _error = '';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      _loading = false;
    }
  }

  Future<void> _end(int session) async {
    setState(() => _confirm = null);
    try {
      await _ask(end: {'id': widget.id, 'session': session});
    } catch (e) {
      showToast(e.toString());
    }
    await _load();
  }

  Widget _row(Map<String, dynamic> p) {
    final muted = Theme.of(context).textTheme.bodyMedium?.color?.withOpacity(0.65);
    final session = p['id'] as int;
    final kinds = (p['kinds'] is List ? p['kinds'] as List : const []).join(', ');
    final since = DateTime.fromMillisecondsSinceEpoch(((p['since'] ?? 0) as num).toInt() * 1000);
    final at = TimeOfDay.fromDateTime(since).format(context);
    final today = DateUtils.isSameDay(since, DateTime.now());
    final when = today ? at : '${since.year}-${'${since.month}'.padLeft(2, '0')}-${'${since.day}'.padLeft(2, '0')} $at';
    final red = TextButton.styleFrom(foregroundColor: Colors.redAccent);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['name']}${p['you'] == true ? ' (you)' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text([kinds, 'since $when', (p['detail'] ?? '').toString()].where((e) => e.isNotEmpty).join(' · '),
                style: TextStyle(fontSize: 12, color: muted)),
          ]),
        ),
        const SizedBox(width: 12),
        if (p['ending'] == true)
          Text('Disconnecting…', style: TextStyle(fontSize: 12, color: muted))
        else if (p['can_end'] == true && _confirm == session) ...[
          TextButton(onPressed: () => setState(() => _confirm = null), child: const Text('Keep')),
          TextButton(style: red, onPressed: () => _end(session), child: const Text('Disconnect now')),
        ] else if (p['can_end'] == true)
          TextButton(style: red, onPressed: () => setState(() => _confirm = session), child: const Text('Disconnect')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 420, maxHeight: 360),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (people == null && _error.isEmpty) const LinearProgressIndicator(),
          if (_error.isNotEmpty) Text(_error, style: const TextStyle(color: Colors.redAccent)),
          if (people != null && people.isEmpty) const Text('Nobody is connected right now.'),
          ...?people?.map(_row),
          if (people != null && people.any((p) => p['can_end'] == true))
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Disconnecting ends the session. The person keeps their access and can connect again.',
                  style: TextStyle(fontSize: 12)),
            ),
        ]),
      ),
    );
  }
}


/// NTA Viewer header, left side: the NTA logo (with "National Technology Associates" in the image),
/// the app name and the build number.
class NtaViewerBrand extends StatelessWidget {
  const NtaViewerBrand({super.key});
  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodyMedium?.color?.withOpacity(0.65);
    // Left edge lines up with the host list below (20 px); text sits under the logo's left edge.
    return Padding(
      padding: const EdgeInsets.only(left: 20, right: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Image.asset(
              Theme.of(context).brightness == Brightness.dark ? 'assets/logo_dark.png' : 'assets/logo_light.png',
              height: 64, fit: BoxFit.contain, alignment: Alignment.centerLeft,
              errorBuilder: (_, __, ___) => Image.asset('assets/logo.png', height: 64)),
          const SizedBox(height: 12),
          const Text('NTA Remote Connect',
              style: TextStyle(color: Color(0xFFD0144A), fontWeight: FontWeight.w600, fontSize: 17, height: 1.2)),
          const SizedBox(height: 4),
          Tooltip(
              message: 'Build ${bind.mainGetNtaBuild()}',
              child: Text('Version ${bind.mainGetNtaVersion()}', style: TextStyle(fontSize: 12.5, color: muted, height: 1.2))),
        ],
      ),
    );
  }
}

/// NTA Viewer header: the settings gear on the Connect row.
class NtaSettingsGear extends StatelessWidget {
  const NtaSettingsGear({super.key});
  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Settings',
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () {
          if (DesktopSettingPage.tabKeys.isNotEmpty) {
            DesktopSettingPage.switch2page(DesktopSettingPage.tabKeys[0]);
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(Icons.settings, size: 22, color: Theme.of(context).textTheme.titleLarge?.color?.withOpacity(0.6)),
        ),
      ),
    );
  }
}


/// NTA: collapsed groups in the Viewer's Groups list, remembered between launches.
final RxList<String> ntaCollapsedGroups = (() {
  try {
    final v = bind.mainGetLocalOption(key: 'nta-collapsed-groups');
    return v.isEmpty ? <String>[] : List<String>.from(jsonDecode(v) as List);
  } catch (_) {
    return <String>[];
  }
})()
    .obs;

void ntaToggleGroup(String name) {
  if (ntaCollapsedGroups.contains(name)) {
    ntaCollapsedGroups.remove(name);
  } else {
    ntaCollapsedGroups.add(name);
  }
  bind.mainSetLocalOption(key: 'nta-collapsed-groups', value: jsonEncode(ntaCollapsedGroups.toList()));
}


/// NTA: complete locally stored peers (Recent, Favourites) with what NTA Remote's group list knows.
void ntaFillFromGroup(List<Peer> peers) {
  if (!bind.isOutgoingOnly()) return;
  final byId = {for (final p in gFFI.groupModel.peers) p.id: p};
  for (final p in peers) {
    final g = byId[p.id];
    final name = ntaNames[p.id] ?? g?.alias ?? '';
    if (name.isNotEmpty) p.alias = name;
    if (g == null) continue;
    if (p.platform.isEmpty) p.platform = g.platform;
    if (p.hostname.isEmpty) p.hostname = g.hostname;
    if (p.username.isEmpty) p.username = g.username;
  }
}


/// NTA: when a session starts, ask NTA Remote for the computer's name, store it as the alias and
/// retitle the session tab / window, so they show the name even for a computer opened by ID or
/// from Recent before the group list loaded.
Future<void> ntaApplyName(String id) async {
  if (!bind.isOutgoingOnly()) return;
  if (bind.mainGetLocalOption(key: 'access_token').isEmpty) return;
  try {
    final api = await bind.mainGetApiServer();
    final resp = await http
        .get(Uri.parse('$api/api/nta/peer-name').replace(queryParameters: {'id': id}), headers: getHttpHeaders())
        .timeout(const Duration(seconds: 6));
    if (resp.statusCode != 200) return;
    final name = (jsonDecode(resp.body)['name'] ?? '').toString().trim();
    if (name.isEmpty) return;
    if (bind.mainGetPeerOptionSync(id: id, key: 'alias') != name) {
      await bind.mainSetPeerAlias(id: id, alias: name);
    }
    final label = DesktopTab.tablabelGetter(id); // shared per computer: updates the visible tab
    if (label.value != name) label.value = name;
    if (kWindowId != null) {
      WindowController.fromWindowId(kWindowId!).setTitle(getWindowNameWithId(id));
    }
  } catch (_) {}
}

/// NTA: asks for a new name for [id] and saves it on NTA Remote, so everyone sees it: the website,
/// every Viewer and the host itself.
void ntaRenameDialog(String id) {
  final oldName = ntaNames[id] ?? bind.mainGetPeerOptionSync(id: id, key: 'alias');
  renameDialog(
    oldName: oldName,
    validator: (v) {
      final name = (v ?? '').trim();
      if (name.isEmpty) return 'Enter a name.';
      if (name.length > 80) return 'Use at most 80 characters.';
      return null;
    },
    onSubmit: (name) async {
      if (name == oldName) return;
      final error = await _ntaRename(id, name);
      showToast(error.isEmpty ? 'Renamed to $name' : error);
    },
  );
}

/// Returns an empty string when the name was saved, otherwise what went wrong.
Future<String> _ntaRename(String id, String name) async {
  const failed = 'The name was not changed';
  try {
    final api = await bind.mainGetApiServer();
    final headers = getHttpHeaders()..['Content-Type'] = 'application/json';
    final resp = await http
        .post(Uri.parse('$api/api/nta/peer-name'), headers: headers, body: jsonEncode({'id': id, 'name': name}))
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      var why = '';
      try {
        why = (jsonDecode(utf8.decode(resp.bodyBytes))['error'] ?? '').toString();
      } catch (_) {}
      return why.isEmpty ? '$failed (${resp.statusCode}).' : '$failed: $why';
    }
  } catch (_) {
    return '$failed: NTA Remote could not be reached.';
  }
  ntaNames[id] = name;
  await bind.mainSetPeerAlias(id: id, alias: name);
  bind.mainLoadRecentPeers();
  bind.mainLoadFavPeers();
  gFFI.groupModel.pull(quiet: true);
  // Sessions run in their own windows: retitle the tabs that are open for this computer.
  try {
    for (final w in await DesktopMultiWindow.getAllSubWindowIds()) {
      DesktopMultiWindow.invokeMethod(w, kNtaEventRenamed, id).catchError((_) => null);
    }
  } catch (_) {}
  return '';
}

const kNtaEventRenamed = 'nta_renamed';

/// In a session window: [id] was renamed, so refresh its tab from the stored name.
void ntaOnRenamed(String id) {
  if (Get.isRegistered<RxString>(tag: PeerStringOption.tag(id, 'tabLabel'))) {
    DesktopTab.tablabelGetter(id);
  }
}
