// NTA modifications (see NTA-MODIFICATIONS.md): small UI helpers for the NTA apps.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// The app's name for people ("NTA Remote Host"); empty on a stock RustDesk build.
String ntaDisplayName() => bind.mainGetHardOption(key: 'nta-display-name');

String ntaComputerName() {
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
