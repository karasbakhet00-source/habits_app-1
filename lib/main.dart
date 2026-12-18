import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.init();
  runApp(const HabitsApp());
}

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    try {
      tz.initializeTimeZones();
      try {
        tz.setLocalLocation(tz.getLocation('Africa/Cairo'));
      } catch (_) {
        tz.setLocalLocation(tz.UTC);
      }

      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const settings = InitializationSettings(android: androidInit);
      await _plugin.initialize(settings);

      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();
      _initialized = true;
    } catch (_) {
      // تجاهل أي فشل بيئي أثناء التهيئة حتى لا يتوقف التطبيق
    }
  }

  Future<void> scheduleDailyReminder({
    required bool enabled,
    required int hour,
    required int minute,
  }) async {
    if (!_initialized) await init();
    try {
      await _plugin.cancel(1001);
      if (!enabled) return;

      final now = tz.TZDateTime.now(tz.local);
      var scheduled = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day,
        hour,
        minute,
      );
      if (!scheduled.isAfter(now)) {
        scheduled = scheduled.add(const Duration(days: 1));
      }

      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'habits_daily_reminder',
          'تذكير المذاكرة اليومي',
          channelDescription: 'تنبيه يومي لمتابعة مهام وعادات المذاكرة',
          importance: Importance.high,
          priority: Priority.high,
        ),
      );

      await _plugin.zonedSchedule(
        1001,
        'Habits — وقت المذاكرة',
        'راجع مهامك اليومية وحافظ على السلسلة 🔥',
        scheduled,
        details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } catch (_) {
      // يظل الإعداد محفوظًا في SharedPreferences حتى لو لم يُدعم في بيئة معينة
    }
  }
}

class HabitsApp extends StatelessWidget {
  const HabitsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Habits',
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0C0E16),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF9D8CFF),
          secondary: Color(0xFF38E8B0),
          surface: Color(0xFF151826),
        ),
      ),
      home: const HabitsHomePage(),
    );
  }
}

class StudyTask {
  final String id;
  String subject;
  String lesson;
  int targetMinutes;
  int completedMinutes;
  int streak;
  bool completed;

  StudyTask({
    required this.id,
    required this.subject,
    required this.lesson,
    this.targetMinutes = 30,
    this.completedMinutes = 0,
    this.streak = 0,
    this.completed = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'subject': subject,
        'lesson': lesson,
        'targetMinutes': targetMinutes,
        'completedMinutes': completedMinutes,
        'streak': streak,
        'completed': completed,
      };

  factory StudyTask.fromJson(Map<String, dynamic> json) => StudyTask(
        id: json['id']?.toString() ?? UniqueKey().toString(),
        subject: json['subject'] as String? ?? '',
        lesson: json['lesson'] as String? ?? '',
        targetMinutes: (json['targetMinutes'] as int? ?? 30).clamp(5, 360),
        completedMinutes: (json['completedMinutes'] as int? ?? 0).clamp(0, 9999),
        streak: (json['streak'] as int? ?? 0).clamp(0, 9999),
        completed: json['completed'] as bool? ?? false,
      );
}

class HabitsHomePage extends StatefulWidget {
  const HabitsHomePage({super.key});

  @override
  State<HabitsHomePage> createState() => _HabitsHomePageState();
}

class _HabitsHomePageState extends State<HabitsHomePage> {
  static const _tasksKey = 'habits_tasks_v1';
  static const _dateKey = 'habits_last_date_v1';
  static const _weeklyKey = 'habits_weekly_minutes_v1';
  static const _reminderEnabledKey = 'habits_reminder_enabled_v1';
  static const _reminderHourKey = 'habits_reminder_hour_v1';
  static const _reminderMinuteKey = 'habits_reminder_minute_v1';

  List<StudyTask> tasks = [];
  List<int> weeklyMinutes = List<int>.filled(7, 0);
  int _tab = 0;
  bool _loading = true;
  bool _reminderEnabled = false;
  TimeOfDay _reminderTime = const TimeOfDay(hour: 20, minute: 0);

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  String _todayKey() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  Color _subjectColor(String subject) {
    final s = subject.trim();
    if (s.contains('فيز')) return const Color(0xFF6D5DF6);
    if (s.contains('كيم')) return const Color(0xFF00A896);
    if (s.contains('رياض')) return const Color(0xFFE07A5F);
    if (s.contains('عرب')) return const Color(0xFFD4A373);
    if (s.contains('إنج') || s.contains('انج')) return const Color(0xFF4EA8DE);
    return const Color(0xFF2B245C);
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final rawTasks = prefs.getString(_tasksKey);
    final rawWeekly = prefs.getString(_weeklyKey);
    final lastDate = prefs.getString(_dateKey);
    final today = _todayKey();

    List<StudyTask> loadedTasks;
    if (rawTasks != null && rawTasks.isNotEmpty) {
      final decoded = jsonDecode(rawTasks) as List<dynamic>;
      loadedTasks = decoded
          .map((e) => StudyTask.fromJson(e as Map<String, dynamic>))
          .toList();
    } else {
      loadedTasks = [
        StudyTask(
          id: '1',
          subject: 'فيزياء',
          lesson: 'حل مسائل الدرس الأول',
          targetMinutes: 45,
          completedMinutes: 20,
          streak: 3,
        ),
        StudyTask(
          id: '2',
          subject: 'كيمياء',
          lesson: 'تلخيص المعادلات',
          targetMinutes: 30,
          completedMinutes: 30,
          streak: 2,
          completed: true,
        ),
      ];
    }

    if (rawWeekly != null && rawWeekly.isNotEmpty) {
      final decodedW = (jsonDecode(rawWeekly) as List<dynamic>)
          .map((e) => (e as int? ?? 0))
          .toList();
      if (decodedW.length == 7) {
        weeklyMinutes = decodedW;
      }
    }

    if (lastDate != null && lastDate != today) {
      for (final t in loadedTasks) {
        if (!t.completed) {
          t.streak = 0;
        }
        t.completed = false;
        t.completedMinutes = 0;
      }
      final dayIndex = DateTime.now().weekday - 1;
      weeklyMinutes[dayIndex] = 0;
    }

    final reminderEnabled = prefs.getBool(_reminderEnabledKey) ?? false;
    final reminderHour = prefs.getInt(_reminderHourKey) ?? 20;
    final reminderMinute = prefs.getInt(_reminderMinuteKey) ?? 0;

    if (!mounted) return;
    setState(() {
      tasks = loadedTasks;
      _reminderEnabled = reminderEnabled;
      _reminderTime = TimeOfDay(hour: reminderHour, minute: reminderMinute);
      _loading = false;
    });
    await _saveData(prefs: prefs, today: today);
  }

  Future<void> _saveData({SharedPreferences? prefs, String? today}) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    await sp.setString(
      _tasksKey,
      jsonEncode(tasks.map((t) => t.toJson()).toList()),
    );
    await sp.setString(_weeklyKey, jsonEncode(weeklyMinutes));
    await sp.setString(_dateKey, today ?? _todayKey());
    await sp.setBool(_reminderEnabledKey, _reminderEnabled);
    await sp.setInt(_reminderHourKey, _reminderTime.hour);
    await sp.setInt(_reminderMinuteKey, _reminderTime.minute);
  }

  double get progress => tasks.isEmpty
      ? 0
      : tasks.where((t) => t.completed).length / tasks.length;

  void _toggleTask(StudyTask task, bool value) {
    setState(() {
      if (value && !task.completed) {
        task.completed = true;
        task.streak += 1;
        if (task.completedMinutes < task.targetMinutes) {
          final diff = task.targetMinutes - task.completedMinutes;
          task.completedMinutes = task.targetMinutes;
          final idx = DateTime.now().weekday - 1;
          weeklyMinutes[idx] += diff;
        }
      } else if (!value && task.completed) {
        task.completed = false;
        if (task.streak > 0) task.streak -= 1;
      }
    });
    _saveData();
  }

  Future<void> _addTaskDialog() async {
    final sub = TextEditingController();
    final les = TextEditingController();
    final mins = TextEditingController(text: '30');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1A1E30),
          title: const Text('إضافة مهمة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: sub,
                decoration: const InputDecoration(labelText: 'المادة'),
              ),
              TextField(
                controller: les,
                decoration: const InputDecoration(labelText: 'الدرس'),
              ),
              TextField(
                controller: mins,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'الهدف (بالدقائق)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إضافة'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && sub.text.trim().isNotEmpty && les.text.trim().isNotEmpty) {
      setState(() {
        tasks.add(
          StudyTask(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            subject: sub.text.trim(),
            lesson: les.text.trim(),
            targetMinutes: (int.tryParse(mins.text.trim()) ?? 30).clamp(5, 360),
          ),
        );
      });
      await _saveData();
    }
    sub.dispose();
    les.dispose();
    mins.dispose();
  }

  Future<void> _openTimer(StudyTask task) async {
    final added = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF151826),
      builder: (_) => _TimerSheet(task: task),
    );
    if (added != null && added > 0) {
      setState(() {
        task.completedMinutes += added;
        final idx = DateTime.now().weekday - 1;
        weeklyMinutes[idx] += added;
        if (task.completedMinutes >= task.targetMinutes && !task.completed) {
          task.completed = true;
          task.streak += 1;
        }
      });
      await _saveData();
    }
  }

  Future<void> _exportJson() async {
    final payload = const JsonEncoder.withIndent('  ').convert({
      'date': _todayKey(),
      'weeklyMinutes': weeklyMinutes,
      'tasks': tasks.map((t) => t.toJson()).toList(),
    });
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ بيانات JSON إلى الحافظة')),
    );
  }

  Future<void> _importJsonDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1A1E30),
          title: const Text('استيراد JSON'),
          content: TextField(
            controller: ctrl,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: 'الصق JSON هنا...',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('استيراد'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && ctrl.text.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(ctrl.text.trim()) as Map<String, dynamic>;
        final rawList = decoded['tasks'] as List<dynamic>? ?? [];
        final imported = rawList
            .map((e) => StudyTask.fromJson(e as Map<String, dynamic>))
            .toList();
        if (imported.isNotEmpty) {
          setState(() {
            tasks = imported;
            final rawW = decoded['weeklyMinutes'] as List<dynamic>?;
            if (rawW != null && rawW.length == 7) {
              weeklyMinutes = rawW.map((e) => e as int? ?? 0).toList();
            }
          });
          await _saveData();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم استيراد البيانات بنجاح')),
          );
        }
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('صيغة JSON غير صحيحة')),
        );
      }
    }
    ctrl.dispose();
  }

  Future<void> _pickReminderTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _reminderTime,
    );
    if (picked == null) return;
    setState(() => _reminderTime = picked);
    await _saveData();
    if (_reminderEnabled) {
      await NotificationService.instance.scheduleDailyReminder(
        enabled: true,
        hour: picked.hour,
        minute: picked.minute,
      );
    }
  }

  Future<void> _toggleReminder(bool enabled) async {
    setState(() => _reminderEnabled = enabled);
    await _saveData();
    await NotificationService.instance.scheduleDailyReminder(
      enabled: enabled,
      hour: _reminderTime.hour,
      minute: _reminderTime.minute,
    );
  }

  @override
  Widget build(BuildContext context) {
    final done = tasks.where((t) => t.completed).length;
    final formattedTime =
        '${_reminderTime.hour.toString().padLeft(2, '0')}:${_reminderTime.minute.toString().padLeft(2, '0')}';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const Text('Habits', style: TextStyle(fontWeight: FontWeight.bold)),
          actions: [
            IconButton(
              icon: const Icon(Icons.copy_all_outlined),
              tooltip: 'تصدير JSON',
              onPressed: _exportJson,
            ),
          ],
        ),
        floatingActionButton: _tab == 0
            ? FloatingActionButton.extended(
                onPressed: _addTaskDialog,
                backgroundColor: const Color(0xFF9D8CFF),
                foregroundColor: const Color(0xFF0C0E16),
                icon: const Icon(Icons.add),
                label: const Text('إضافة مهمة'),
              )
            : null,
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _tab == 0
                ? _buildTodayTab(done)
                : _tab == 1
                    ? _buildStatsTab()
                    : _buildToolsTab(formattedTime),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.today), label: 'اليوم'),
            NavigationDestination(icon: Icon(Icons.bar_chart), label: 'الإحصائيات'),
            NavigationDestination(icon: Icon(Icons.tune), label: 'أدوات'),
          ],
        ),
      ),
    );
  }

  Widget _buildTodayTab(int done) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 104),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              colors: [Color(0xFF6D5DF6), Color(0xFF2B245C)],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('إنجاز اليوم', style: TextStyle(fontSize: 18)),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        for (final t in tasks) {
                          t.completed = false;
                        }
                      });
                      _saveData();
                    },
                    child: const Text('تصفير', style: TextStyle(color: Colors.white)),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${(progress * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF38E8B0),
                    ),
                  ),
                  Text('$done من ${tasks.length} مهام'),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: progress,
                color: const Color(0xFF38E8B0),
                backgroundColor: Colors.white24,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ...tasks.map((t) {
          final accent = _subjectColor(t.subject);
          return Card(
            color: const Color(0xFF151826),
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              leading: Checkbox(
                value: t.completed,
                activeColor: const Color(0xFF38E8B0),
                onChanged: (v) => _toggleTask(t, v ?? false),
              ),
              title: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(left: 6),
                    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                  ),
                  Expanded(
                    child: Text(
                      t.subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              subtitle: Text(
                '${t.lesson} • ${t.completedMinutes}/${t.targetMinutes} د • 🔥 ${t.streak}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.play_circle_fill, color: Color(0xFF9D8CFF)),
                onPressed: () => _openTimer(t),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildStatsTab() {
    const days = ['إث', 'ثل', 'أر', 'خم', 'جم', 'سب', 'أح'];
    final maxVal = weeklyMinutes.fold<int>(1, (a, b) => a > b ? a : b);
    final totalWeek = weeklyMinutes.fold<int>(0, (a, b) => a + b);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: const Color(0xFF151826),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('إجمالي دقائق الأسبوع', style: TextStyle(fontSize: 16)),
                const SizedBox(height: 6),
                Text(
                  '$totalWeek دقيقة',
                  style: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF38E8B0),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  height: 170,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: List.generate(7, (i) {
                      final h = (weeklyMinutes[i] / maxVal) * 120;
                      return Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text('${weeklyMinutes[i]}', style: const TextStyle(fontSize: 11)),
                          const SizedBox(height: 4),
                          Container(
                            width: 24,
                            height: h.clamp(6, 120).toDouble(),
                            decoration: BoxDecoration(
                              color: const Color(0xFF9D8CFF),
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(days[i]),
                        ],
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToolsTab(String formattedTime) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: const Color(0xFF151826),
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('تذكير يومي'),
                subtitle: Text('الموعد: $formattedTime'),
                value: _reminderEnabled,
                onChanged: _toggleReminder,
              ),
              ListTile(
                leading: const Icon(Icons.schedule),
                title: const Text('تغيير موعد التذكير'),
                subtitle: Text(formattedTime),
                onTap: _pickReminderTime,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.upload_file),
                title: const Text('تصدير JSON إلى الحافظة'),
                onTap: _exportJson,
              ),
              ListTile(
                leading: const Icon(Icons.download),
                title: const Text('استيراد JSON'),
                onTap: _importJsonDialog,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TimerSheet extends StatefulWidget {
  final StudyTask task;
  const _TimerSheet({required this.task});

  @override
  State<_TimerSheet> createState() => _TimerSheetState();
}

class _TimerSheetState extends State<_TimerSheet> {
  late int left = widget.task.targetMinutes * 60;
  int elapsed = 0;
  Timer? timer;

  void toggle() {
    if (timer != null) {
      timer?.cancel();
      timer = null;
      setState(() {});
      return;
    }
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (left <= 1) {
        toggle();
        return;
      }
      setState(() {
        left--;
        elapsed++;
      });
    });
    setState(() {});
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = (left ~/ 60).toString().padLeft(2, '0');
    final s = (left % 60).toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.task.subject, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          Text('$m:$s', style: const TextStyle(fontSize: 48, color: Color(0xFF38E8B0))),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton(onPressed: toggle, child: Text(timer == null ? 'ابدأ' : 'إيقاف')),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () => Navigator.pop(context, (elapsed / 60).round().clamp(1, 999)),
                child: const Text('تسجيل'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
