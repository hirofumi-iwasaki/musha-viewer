import 'dart:convert';

import 'package:flutter/material.dart';

import 'localization.dart';

/// Presents each verification result independently; trust is not a verdict on
/// the truth of the image or its contents.
class TrustResults extends StatelessWidget {
  const TrustResults({super.key, required this.result, this.online = false});

  final Map<String, dynamic> result;
  final bool online;

  @override
  Widget build(BuildContext context) {
    String state(Object? value, {bool integrity = false}) => switch (value) {
      'valid' => integrity ? 'Match' : 'Valid',
      'invalid' => integrity ? 'Mismatch' : 'Invalid',
      _ => 'Unable to determine',
    };
    final list = result['trust_list'];
    final hosts = result['online_hosts'];
    final safeHosts = hosts is List
        ? hosts
              .whereType<String>()
              .where((host) => RegExp(r'^[a-zA-Z0-9.:-]+$').hasMatch(host))
              .toList()
        : const <String>[];
    final details = {...result, if (hosts != null) 'online_hosts': safeHosts};
    String trust(String field, String reasonField, String purpose) {
      final value = result[field];
      final reason = result[reasonField];
      final info = list is Map ? list[purpose] : null;
      final current = info is Map && info['status'] == 'current';
      if (value == 'absent' && purpose == 'tsa' && reason == 'no_timestamp') {
        return 'None';
      }
      if (result['status'] == 'present' &&
          current &&
          value == 'trusted' &&
          reason == 'official_list') {
        return 'Chain verified against the official list';
      }
      if (current && value == 'untrusted' && reason == 'no_chain') {
        return 'No chain to the official list';
      }
      return 'Unable to determine';
    }

    String reason(Object? value) => switch (value) {
      'stale' => 'List update needed',
      'not_yet_valid' => 'List is not yet valid',
      'invalid_list' => 'List is invalid',
      'clock_unavailable' => 'Verification time unavailable',
      'credential_invalid' => 'Certificate expired or invalid',
      'configuration_error' => 'Trust configuration unavailable',
      'contradictory_evidence' => 'Conflicting evidence',
      'missing_or_mismatched_uri' => 'List identifier missing or mismatched',
      'missing_or_mismatched_evidence' ||
      'missing_evidence' => 'Insufficient evidence',
      _ => '',
    };
    Widget row(String label, String value) =>
        Text('${tr(context, label)}: ${tr(context, value)}');
    final warnings = <String>[
      if (result['signature'] == 'invalid') 'Signature invalid',
      if (result['integrity'] == 'invalid') 'Original integrity mismatch',
      if (result['claim_integrity'] == 'invalid') 'Claim integrity mismatch',
      if (online && result['online_ocsp_status'] == 'revoked')
        'Certificate revoked'
      else if (result['credential_warning'] == 'revoked')
        'Certificate revoked at verification time',
      if (result['credential_warning'] == 'outside_validity' ||
          result['credential_warning'] == 'invalid')
        'Certificate expired or invalid',
    ];
    String listReason(String purpose, String field) {
      final info = list is Map ? list[purpose] : null;
      final listStatus = info is Map ? reason(info['status']) : '';
      return listStatus.isNotEmpty ? listStatus : reason(result[field]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final warning in warnings)
          Text(
            tr(context, warning),
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontWeight: FontWeight.bold,
            ),
          ),
        if (result['status'] == 'error' && result['error'] != null)
          SelectableText(tr(context, 'Error: ${result['error']}')),
        row('Credentials', switch (result['status']) {
          'present' => 'Present',
          'absent' => 'None',
          'remote' => 'Remote reference',
          'unsupported' => 'Unsupported format',
          'error' => 'Failed',
          _ => 'Unable to determine',
        }),
        row('SDK validation', switch (result['validation_state']) {
          'Trusted' || 'Valid' => 'Valid',
          'Invalid' => 'Invalid',
          _ => 'Unable to determine',
        }),
        row('Signature', state(result['signature'])),
        row('Original integrity', state(result['integrity'], integrity: true)),
        row(
          'Claim integrity',
          state(result['claim_integrity'], integrity: true),
        ),
        row('Signer certificate', trust('trust', 'trust_reason', 'manifest')),
        if (listReason('manifest', 'trust_reason').isNotEmpty)
          row('Signer list status', listReason('manifest', 'trust_reason')),
        row(
          'Timestamp authority',
          trust('timestamp_trust', 'timestamp_trust_reason', 'tsa'),
        ),
        if (listReason('tsa', 'timestamp_trust_reason').isNotEmpty)
          row(
            'Timestamp list status',
            listReason('tsa', 'timestamp_trust_reason'),
          ),
        if (online)
          row('Revocation check', switch (result['online_ocsp_status']) {
            'revoked' => 'Revoked',
            'good' when result['online_complete'] == true => 'Not revoked',
            _ => 'Incomplete',
          })
        else
          row('Revocation check', 'Not requested'),
        Material(
          color: Colors.transparent,
          child: ExpansionTile(
            title: Text(
              tr(
                context,
                online ? 'Online verification details' : 'Verification details',
              ),
            ),
            children: [
              if (online && result['online_request_count'] is num)
                Text(
                  tr(
                    context,
                    'Online request attempts: ${result['online_request_count']}',
                  ),
                ),
              if (online && safeHosts.isNotEmpty)
                Text(
                  tr(
                    context,
                    'Requested hosts (may not have been contacted): ${safeHosts.join(', ')}',
                  ),
                ),
              if (list is Map)
                for (final purpose in ['manifest', 'tsa'])
                  if (list[purpose] is Map) ...[
                    Text(
                      tr(
                        context,
                        purpose == 'manifest'
                            ? 'Signer list'
                            : 'Timestamp list',
                      ),
                    ),
                    for (final field in [
                      'uri',
                      'sequence',
                      'issued_at',
                      'next_update',
                      'pem_sha256',
                      'status',
                    ])
                      if (list[purpose][field] != null)
                        SelectableText('$field: ${list[purpose][field]}'),
                  ],
              if (result['trust_reason'] != null)
                SelectableText('trust_reason: ${result['trust_reason']}'),
              if (result['timestamp_trust_reason'] != null)
                SelectableText(
                  'timestamp_trust_reason: ${result['timestamp_trust_reason']}',
                ),
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(details),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
