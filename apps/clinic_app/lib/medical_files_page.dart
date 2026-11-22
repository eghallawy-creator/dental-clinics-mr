import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'medical_tus_client.dart';

class MedicalFilesPage extends StatefulWidget {
  const MedicalFilesPage({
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
  State<MedicalFilesPage> createState() => _MedicalFilesPageState();
}

class _MedicalFilesPageState extends State<MedicalFilesPage> {
  final files = <Map<String, dynamic>>[];
  bool loading = true;
  bool uploading = false;
  String? error;
  int sentBytes = 0;
  int totalBytes = 0;

  late final MedicalTusClient tusClient = MedicalTusClient(widget.api);

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final data = await widget.api.list(
        '/api/v1/patients/${widget.patientId}/medical-files',
      );
      if (!mounted) return;
      setState(() { files..clear()..addAll(data); });
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر تحميل قائمة الملفات الطبية.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> pickAndUpload() async {
    if (!widget.canWrite || uploading) return;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'pdf', 'dcm', 'dicom'],
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.isEmpty || !mounted) return;

    final picked = result.files.single;
    final path = picked.path;
    final contentType = MedicalTusClient.contentTypeForFileName(picked.name);
    if (path == null || contentType == null) {
      setState(() => error = 'تعذر قراءة الملف من مزود الملفات. اختر نسخة محفوظة على الجهاز بصيغة PNG أو JPG أو PDF أو DICOM.');
      return;
    }

    final file = File(path);
    final size = await file.length();
    if (size < 1 || size > MedicalTusClient.maxFileBytes) {
      setState(() => error = 'حجم الملف يجب أن يكون بين 1 بايت و64 ميغابايت.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تأكيد رفع ملف طبي'),
        content: Text(
          'الملف: ${picked.name}\n'
          'الحجم: ${_formatBytes(size)}\n\n'
          'تأكد أن الملف يخص هذا المريض قبل المتابعة. '
          'سيُرفع على أجزاء، ويُفحص قبل اعتماده.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('رفع آمن'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      uploading = true;
      error = null;
      sentBytes = 0;
      totalBytes = size;
    });

    try {
      await tusClient.uploadFile(
        file: file,
        patientId: widget.patientId,
        fileName: picked.name,
        contentType: contentType,
        onProgress: (sent, total) {
          if (!mounted) return;
          setState(() { sentBytes = sent; totalBytes = total; });
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم رفع الملف الطبي وفحصه واعتماده بنجاح.')),
        );
      }
      await refresh();
    } on MedicalFileRejectedException {
      if (mounted) setState(() => error = 'رفض فحص ClamAV الملف؛ لم يُحفظ في سجل المريض.');
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'تعذر إكمال الرفع. أعد اختيار الملف نفسه لاستئناف الرفع من آخر جزء محفوظ.');
      }
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  Future<void> download(Map<String, dynamic> item) async {
    try {
      final bytes = await widget.api.downloadBytes(
        '/api/v1/patients/${widget.patientId}/medical-files/${item['id']}',
      );
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ الملف الطبي',
        fileName: item['originalFileName']?.toString() ?? 'medical-file',
        bytes: bytes,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(savedPath == null
              ? 'لم يتم اختيار مكان لحفظ الملف.'
              : 'تم تنزيل الملف إلى المكان الذي اخترته.'),
        ),
      );
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر تنزيل الملف الطبي. تحقق من الاتصال والصلاحيات ثم أعد المحاولة.');
    }
  }

  String _formatBytes(int value) {
    if (value < 1024) return '$value B';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
    return '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatDate(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return 'التاريخ غير متاح';
    final local = parsed.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final progress = totalBytes == 0 ? 0.0 : (sentBytes / totalBytes).clamp(0.0, 1.0).toDouble();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('الملفات الطبية — ${widget.patientName}'),
          actions: [
            IconButton(
              onPressed: loading || uploading ? null : refresh,
              tooltip: 'تحديث',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Text(
                  'الملفات الطبية بيانات حساسة. تُرفع عبر اتصال آمن على أجزاء، '
                  'وتُفحص بمضاد الفيروسات قبل اعتمادها، ثم تُخزّن وفق إعدادات التشفير المعتمدة في الخادم. '
                  'إذا انقطع الاتصال، اختر الملف نفسه مرة أخرى لاستئناف الرفع.',
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (widget.canWrite)
              FilledButton.icon(
                onPressed: uploading ? null : pickAndUpload,
                icon: const Icon(Icons.upload_file),
                label: const Text('اختيار ملف طبي ورفعه'),
              ),
            if (uploading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 6),
              Text('تم رفع ${_formatBytes(sentBytes)} من ${_formatBytes(totalBytes)}'),
            ],
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(error!, style: const TextStyle(color: Colors.red)),
              ),
            const SizedBox(height: 10),
            Text(
              'الملفات المسجلة: ${files.length}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (loading) const Center(child: CircularProgressIndicator()),
            if (!loading && files.isEmpty)
              const ListTile(title: Text('لا توجد ملفات طبية مسجلة لهذا المريض.')),
            for (final item in files)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: Text(item['originalFileName']?.toString() ?? 'ملف طبي'),
                  subtitle: Text(
                    '${item['contentType'] ?? ''} · '
                    '${_formatBytes((item['byteLength'] as num?)?.toInt() ?? 0)}\n'
                    '${_formatDate(item['createdAt'])}',
                  ),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'تنزيل الملف',
                    onPressed: uploading ? null : () => download(item),
                    icon: const Icon(Icons.download),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
