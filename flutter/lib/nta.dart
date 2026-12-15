// NTA modifications (see NTA-MODIFICATIONS.md): small UI helpers for the NTA apps.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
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

/// NTA: guided Mac setup for NTA Remote Viewer. Lists what the Viewer needs on this Mac with a live
/// status, opens the exact System Settings pane for each, clears a stale permission entry left by an
/// earlier build (an ad-hoc signed build is a new app to macOS), and relaunches the app, which Input
/// Monitoring needs before it takes effect.
Future<void> ntaShowMacSetup(BuildContext context) async {
  const bundleId = 'com.ntechassoc.remote.viewer';
  Future<bool> micOk() async =>
      (await osxCanRecordAudio()) == PermissionAuthorizeType.authorized;
  bool keyboard = bind.mainIsCanInputMonitoring(prompt: false);
  bool mic = await micOk();
  bool grantedThisRun = false;
  Timer? poll;
  await showDialog(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
      poll ??= Timer.periodic(const Duration(seconds: 1), (_) async {
        final k = bind.mainIsCanInputMonitoring(prompt: false);
        final m = await micOk();
        if (k != keyboard || m != mic) {
          if (k && !keyboard) grantedThisRun = true;
          keyboard = k;
          mic = m;
          if (ctx.mounted) setState(() {});
        }
      });
      Widget row(String title, String why, bool ok, List<Widget> actions) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(ok ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: ok ? Colors.green : Colors.orange, size: 22),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(why, style: const TextStyle(fontSize: 12)),
                if (!ok) Wrap(spacing: 8, runSpacing: 4, children: actions),
              ])),
            ]),
          );
      return AlertDialog(
        title: const Text('Set up NTA Remote Viewer on this Mac'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            row(
              '1. Input Monitoring',
              'Lets your keyboard reach the remote computer (shortcuts, special keys). '
                  'Switch on NTA-Remote-Viewer in the list. If it is already on and this stays orange, '
                  'click "Clear old entry", then switch it on again.',
              keyboard,
              [
                TextButton(
                    onPressed: () {
                      bind.mainIsCanInputMonitoring(prompt: true);
                      launchUrl(Uri.parse(
                          'x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent'));
                    },
                    child: const Text('Open settings')),
                TextButton(
                    onPressed: () async {
                      await Process.run('tccutil', ['reset', 'ListenEvent', bundleId]);
                      bind.mainIsCanInputMonitoring(prompt: true);
                      launchUrl(Uri.parse(
                          'x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent'));
                    },
                    child: const Text('Clear old entry')),
              ],
            ),
            row(
              '2. Microphone (optional)',
              'Only for voice calls with the person at the remote computer.',
              mic,
              [
                TextButton(
                    onPressed: () async {
                      await osxRequestAudio();
                      launchUrl(Uri.parse(
                          'x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone'));
                    },
                    child: const Text('Allow')),
              ],
            ),
            if (grantedThisRun)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('macOS applies Input Monitoring after the app restarts.',
                    style: TextStyle(fontSize: 12)),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
          if (keyboard || grantedThisRun)
            ElevatedButton(
                onPressed: ntaRelaunch,
                child: const Text('Restart NTA Remote Viewer')),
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
