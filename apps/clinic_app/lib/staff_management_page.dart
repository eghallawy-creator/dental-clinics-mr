import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Owner-only UI. The API is responsible for role checks and enforcing
/// the five-active-account limit, not the visible widgets.
class ClinicStaffPage extends StatefulWidget {
  const ClinicStaffPage({super.key, required this.api});
  final DentalApi api;
  @override
  State<ClinicStaffPage> createState() => _ClinicStaffPageState();
}

class _ClinicStaffPageState extends State<ClinicStaffPage> {
  List<Map<String, dynamic>> members = [];
  bool busy = true;
  String? error;
  static const roles = <String, String>{
    'dentist':'طبيب أسنان',
    'assistant':'مساعد طبي',
    'reception':'الاستقبال',
    'accountant':'المحاسب',
  };
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    if (mounted) setState(() { busy = true; error = null; });
    try {
      final data = await widget.api.list('/api/v1/staff');
      if (mounted) setState(() => members = data);
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر تحميل حسابات العيادة. قد تكون الجلسة غير صالحة.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addMember() async {
    if(members.length >= 5) {
      setState(() => error = 'الحد الأعلى خمسة حسابات نشطة، بما فيها حساب صاحب العيادة.');
      return;
    }
    final name = TextEditingController();
    final email = TextEditingController();
    final password = TextEditingController();
    String role = 'assistant';
    final data = await showDialog<Map<String,String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, redraw) => AlertDialog(
        title: const Text('إضافة حساب تجريبي للعيادة'),
        content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('استخدم بيانات اختبار فقط. إنشاء دعوات آمنة للموظفين غير مكتمل بعد.'),
            TextField(controller: name,
              decoration: const InputDecoration(labelText: 'اسم المستخدم')),
            const SizedBox(height: 10),
            TextField(controller: email, keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
            const SizedBox(height: 10),
            TextField(controller: password, obscureText: true,
              decoration: const InputDecoration(labelText: 'كلمة مرور اختبارية (12 حرفًا أو أكثر)')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: role,
              decoration: const InputDecoration(labelText: 'الصلاحية'),
              items: [for (final entry in roles.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value))],
              onChanged: (v) { if(v!=null) redraw(() => role=v); },
            ),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, {
            'name':name.text,'email':email.text,
            'password':password.text,'role':role,
          }),child: const Text('إنشاء حساب')),
        ],
      )),
    );
    name.dispose();email.dispose();password.dispose();
    if(data==null)return;
    if((data['name']??'').trim().isEmpty ||
       (data['email']??'').trim().isEmpty ||
       (data['password']??'').length<12) {
      if(mounted)setState(() => error='الرجاء إدخال الاسم والبريد وكلمة مرور من 12 حرفًا على الأقل.');
      return;
    }
    try {
      await widget.api.call('POST','/api/v1/staff',{
        'name':data['name'],'email':data['email'],
        'password':data['password'],'role':data['role'],
      });
      await refresh();
    } catch (_) {
      if(mounted)setState(() => error='تعذر إنشاء الحساب؛ قد يكون البريد مستخدمًا أو تم الوصول إلى الحد.');
    }
  }

  Future<void> deactivateMember(Map<String,dynamic> member) async {
    if(member['role']=='owner')return;
    final confirm = await showDialog<bool>(
      context:context,
      builder:(ctx) => AlertDialog(
        title: const Text('تعطيل حساب موظف'),
        content: Text('سيُمنع '+(member['name']?.toString()??'الموظف')+
          ' من استخدام الخادم حتى لو كانت لديه جلسة قديمة. هل تريد المتابعة؟'),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تعطيل الحساب')),
        ],
      ),
    );
    if(confirm!=true)return;
    try {
      await widget.api.call('POST','/api/v1/staff/'+member['id'].toString()+'/deactivate');
      await refresh();
    } catch (_) {
      if(mounted)setState(() => error='فشل تعطيل الحساب. تحقق من الاتصال والصلاحيات.');
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('حسابات موظفي العيادة'),
        actions:[IconButton(tooltip:'تحديث',onPressed:refresh,icon:const Icon(Icons.refresh))]),
      body: ListView(padding:const EdgeInsets.all(16),children:[
        const Card(child: Padding(padding: EdgeInsets.all(14),
          child:Text('نسخة تجريبية ببيانات وهمية فقط. '
            'تعطيل الحساب يمنع اتصاله بالخادم عند الطلب التالي؛ '
            'لكن أي نسخة بيانات موجودة على جهاز غير متصل لا يمكن محوها فورًا.'))),
        const SizedBox(height: 10),
        Text('الحسابات النشطة: '+members.length.toString()+'/5',
          style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:8),
        FilledButton.icon(
          onPressed:busy||members.length>=5?null:addMember,
          icon:const Icon(Icons.person_add_alt_1),
          label:const Text('إضافة موظف')),
        if(error!=null) Padding(padding:const EdgeInsets.all(8),
          child:Text(error!,style:const TextStyle(color:Colors.red))),
        if(busy)const Center(child:CircularProgressIndicator()),
        for(final member in members)
          Card(child:ListTile(
            leading:const Icon(Icons.person_outline),
            title:Text(member['name']?.toString()??''),
            subtitle:Text(roles[member['role']]??'صاحب العيادة'),
            trailing:member['role']=='owner'
              ?const Icon(Icons.verified_user_outlined)
              :IconButton(
                tooltip:'تعطيل',
                onPressed:()=>deactivateMember(member),
                icon:const Icon(Icons.person_off_outlined),
              ),
          )),
      ]),
    ),
  );
}
