// NTA modifications (see NTA-MODIFICATIONS.md): small UI helpers for the NTA apps.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;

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
