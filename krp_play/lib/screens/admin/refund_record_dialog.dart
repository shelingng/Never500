import 'package:flutter/material.dart';

import '../../models/refund_policy.dart';
import '../../services/refund_proof.dart';

/// SCRUM-32: the admin records a refund that was paid back by hand, with a
/// photo as proof. Closes with true once [onSave] has finished.
class RefundRecordDialog extends StatefulWidget {
  final String refundReference;
  final String amount;
  final Future<void> Function(String remark, ProofPhoto photo) onSave;
  final Future<ProofPhoto?> Function() pickPhoto;

  const RefundRecordDialog({
    super.key,
    required this.refundReference,
    required this.amount,
    required this.onSave,
    this.pickPhoto = RefundProof.pick,
  });

  @override
  State<RefundRecordDialog> createState() => _RefundRecordDialogState();
}

class _RefundRecordDialogState extends State<RefundRecordDialog> {
  static const _green = Color(0xFF173F32);
  final _note = TextEditingController();
  String? _method;
  ProofPhoto? _photo;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final photo = await widget.pickPhoto();
      if (!mounted || photo == null) return;
      setState(() {
        _error = photo.problem;
        if (_error == null) _photo = photo;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open this photo.');
    }
  }

  Future<void> _save() async {
    if (_method == null || _photo == null) {
      setState(
        () => _error = _method == null
            ? 'Choose how the money was returned.'
            : 'Add a photo as proof.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(refundRecord(_method!, _note.text), _photo!);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      // Keep the dialog, the photo and the note.
      if (mounted) {
        setState(() {
          _saving = false;
          _error = RefundProof.errorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Record refund'),
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.amount,
          style: const TextStyle(
            color: _green,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          widget.refundReference,
          style: const TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 12),
        const Text(
          'Give the money back first, then record it here. '
          'The app does not send any money.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final method in manualRefundMethods.keys)
              ChoiceChip(
                label: Text(method),
                selected: _method == method,
                showCheckmark: false,
                selectedColor: _green,
                labelStyle: TextStyle(
                  color: _method == method ? Colors.white : _green,
                  fontWeight: FontWeight.w700,
                ),
                onSelected: _saving
                    ? null
                    : (_) => setState(() {
                        _method = method;
                        _error = null;
                      }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          manualRefundMethods[_method] ?? 'Choose how you paid it back.',
          style: const TextStyle(color: Colors.black54, fontSize: 13),
        ),
        const SizedBox(height: 10),
        if (_photo != null) ...[
          Image.memory(
            _photo!.bytes,
            height: 150,
            fit: BoxFit.contain,
            cacheWidth: 900,
            semanticLabel: 'Refund proof photo',
            errorBuilder: (_, _, _) =>
                const Text('This photo cannot be shown.'),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton.icon(
          onPressed: _saving ? null : _pick,
          style: OutlinedButton.styleFrom(foregroundColor: _green),
          icon: const Icon(Icons.add_a_photo_outlined, size: 18),
          label: Text(_photo == null ? 'Add photo' : 'Change photo'),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _note,
          enabled: !_saving,
          maxLength: 200,
          decoration: const InputDecoration(
            labelText: 'Note (optional)',
            helperText: 'The student can see the photo and note.',
            helperMaxLines: 2,
            border: OutlineInputBorder(),
          ),
        ),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Color(0xFFB13D35))),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: _green),
        onPressed: _saving ? null : _save,
        child: Text(_saving ? 'Saving...' : 'Save as refunded'),
      ),
    ],
  );
}
