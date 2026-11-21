import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Development-only synthetic PNG lab. There is deliberately NO file picker:
/// this UI cannot select a real patient's photograph or radiograph.
class SyntheticImagesPage extends StatefulWidget {
  const SyntheticImagesPage({
    super.key,
    required this.api,
    required this.patientId,
    required this.patientName,
    required this.canWrite,
  });

  final DentalApi api;
  final String patientId;
  final String patientName;
  final bool canWrite;

  @override
  State<SyntheticImagesPage> createState() => _SyntheticImagesPageState();
}

class _SyntheticImagesPageState extends State<SyntheticImagesPage> {
  // Independently generated 24x24 geometric test graphic; NOT a patient image.
  static const syntheticPng =
      'iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAAOElEQVR4nGN49OoLVRDDCDFIrn8BHH3aHwlHuMRHokHEaEYWH4kGDb5YG3wGUYKGsUEAHA0bzE4TNDUAAAAASUVORK5CYII=';
  final List<Map<String, dynamic>> images = [];
  bool busy = true;
  bool uploading = false;
  String? error;

  String get path => '/api/v1/demo/patients/${widget.patientId}/images';

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    if (!mounted) return;
    setState(() {busy = true; error = null;});
    try {
      final result = await widget.api.list(path);
      if (!mounted) return;
      setState(() {
        images..clear()..addAll(result);
      });
    } catch (_) {
      if (mounted) setState(() =>
          error = 'تعذر قراءة الصور التجريبية؛ الخدمة متاحة فقط في بيئة التطوير.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addSyntheticImage() async {
    if (!widget.canWrite || uploading) return;
    final operationId = newOperationId();
    setState(() {uploading = true; error = null;});
    try {
      await widget.api.call('POST', path, {
        'operationId': operationId,
        'mimeType': 'image/png',
        'base64Data': syntheticPng,
        'caption': 'SYNTHETIC TEST PATTERN - NO PATIENT DATA',
      });
      if (!mounted) return;
      await refresh();
    } catch (_) {
      if (mounted) setState(() =>
          error = 'تعذر رفع الرسم التجريبي. لم يتم إرسال أي صورة حقيقية.');
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  Future<void> viewSyntheticImage(Map<String, dynamic> item) async {
    try {
      final data = Map<String, dynamic>.from(await widget.api.call(
          'GET', '$path/${item['id']}') as Map);
      if (!mounted) return;
      final bytes = base64Decode(data['base64Data'] as String);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('معاينة الرسم التجريبي'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('صورة اصطناعية للاختبار فقط — ليست أشعة أو صورة مريض.'),
            const SizedBox(height: 12),
            Image.memory(bytes, width: 220, height: 220,
                filterQuality: FilterQuality.none),
            const SizedBox(height: 8),
            Text(data['caption']?.toString() ?? ''),
          ]),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر عرض الرسم التجريبي.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('مختبر الصور التجريبية')),
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('ملف تجريبي: ${widget.patientName}',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        const Card(child: Padding(
          padding: EdgeInsets.all(12),
          child: Text('⚠️ يحظر إدخال صور مرضى حقيقيين. هذا المختبر يصنع رسماً هندسياً اصطناعياً فقط. لا يدعم الصور الطبية أو DICOM.'),
        )),
        if (widget.canWrite)
          FilledButton.icon(
            onPressed: uploading ? null : addSyntheticImage,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(uploading ? 'جارٍ إنشاء الرسم...' : 'إضافة رسم اختباري اصطناعي'),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: busy ? null : refresh,
          icon: const Icon(Icons.refresh),
          label: const Text('تحديث القائمة'),
        ),
        if (error != null)
          Padding(padding: const EdgeInsets.all(8),
            child: Text(error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 12),
        Expanded(child: busy
          ? const Center(child: CircularProgressIndicator())
          : images.isEmpty
            ? const Center(child: Text('لم تُحفظ رسوم تجريبية بعد.'))
            : ListView.builder(
                itemCount: images.length,
                itemBuilder: (context, index) {
                  final item = images[index];
                  return Card(child: ListTile(
                    leading: const Icon(Icons.image_outlined),
                    title: Text(item['caption']?.toString() ?? 'رسم اختباري'),
                    subtitle: Text('PNG · ${item['byteLength']} بايت'),
                    trailing: const Icon(Icons.visibility_outlined),
                    onTap: () => viewSyntheticImage(item),
                  ));
                },
              )),
      ]),
    ),
  );
}
