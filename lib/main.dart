import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SumdayApp());
}

// ==================== МОДЕЛИ ДАННЫХ ====================

// ==================== СЕРВИС УВЕДОМЛЕНИЙ И ЗВУКА ====================

// ==================== СЕРВИСЫ УВЕДОМЛЕНИЙ, ЗВУКА И БЭКАПА ====================

class NotificationService {
  static const MethodChannel _channel = MethodChannel('com.local.fitness/notifications');

  static Future<void> requestPermission() async {
    try {
      await _channel.invokeMethod('requestPermission');
    } catch (_) {}
  }

  static Future<void> updateTimerNotification({
    required String title,
    required String text,
    required int progress,
    required int max,
    bool isAlert = false,
    int? startMs,
    String? exercise,
    int? tone,
    double? volume,
    bool soundEnabled = true,
  }) async {
    try {
      await _channel.invokeMethod('showTimer', {
        'title': title,
        'text': text,
        'progress': progress,
        'max': max,
        'isAlert': isAlert,
        'startMs': startMs ?? DateTime.now().millisecondsSinceEpoch,
        'exercise': exercise ?? 'Подход',
        'tone': tone ?? 3,
        'volume': volume ?? 0.8,
        'soundEnabled': soundEnabled,
      });
    } catch (_) {}
  }

  static Future<void> cancelNotification() async {
    try {
      await _channel.invokeMethod('cancelTimer');
    } catch (_) {}
  }
}

class SoundService {
  static const MethodChannel _channel = MethodChannel('com.local.fitness/sound');

  static const List<String> toneNames = [
    'Одиночный пик (Beep)',
    'Двойной сигнал (Ack)',
    'Громкий сигнал (Alert)',
    'Мелодичный колокольчик (Chime)',
  ];

  static Future<void> playTimerBeep({int toneIndex = 0, double volume = 1.0, bool force = false}) async {
    if (!force && !LocalStore.instance.soundEnabled) return;
    try {
      await _channel.invokeMethod('playTone', {
        'tone': toneIndex,
        'volume': volume.clamp(0.0, 1.0),
      });
    } catch (_) {
      try {
        await HapticFeedback.heavyImpact();
      } catch (_) {}
    }
  }
}

class BackupService {
  static const MethodChannel _channel = MethodChannel('com.local.fitness/backup');

  static Future<String?> saveToDownloads(String jsonContent) async {
    try {
      final path = await _channel.invokeMethod<String>('saveToDownloads', {
        'content': jsonContent,
        'fileName': 'sumday_backup.json',
      });
      return path;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> readFromDownloads() async {
    try {
      final content = await _channel.invokeMethod<String>('readFromDownloads', {
        'fileName': 'sumday_backup.json',
      });
      return content;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> pickAndReadBackupFile() async {
    try {
      return await _channel.invokeMethod<String>('pickFile');
    } catch (_) {
      return null;
    }
  }
}

class WorkoutSet {
  final double weight;
  final double reps;
  const WorkoutSet({required this.weight, required this.reps});

  String get weightStr => weight % 1 == 0 ? weight.toInt().toString() : weight.toString();
  String get repsStr => reps % 1 == 0 ? reps.toInt().toString() : reps.toString();

  Map<String, dynamic> toJson() => {'weight': weight, 'reps': reps};
  factory WorkoutSet.fromJson(Map<String, dynamic> m) => WorkoutSet(
        weight: (m['weight'] as num).toDouble(),
        reps: (m['reps'] as num).toDouble(),
      );
}

class WorkoutItem {
  final int id;
  final String date;
  final String exercise;
  final List<WorkoutSet> setsList;
  final String notes;
  final int updatedAt;

  WorkoutItem({
    required this.id,
    required this.date,
    required this.exercise,
    required this.setsList,
    required this.notes,
    required this.updatedAt,
  });

  double effectiveSetWeight(WorkoutSet s) {
    if (s.weight > 0) return s.weight;
    final uWeight = LocalStore.instance.userWeight > 0 ? LocalStore.instance.userWeight : 70.0;
    final lower = exercise.toLowerCase();
    if (lower.contains('пресс') || lower.contains('кор') || lower.contains('скручиван') || lower.contains('гипер')) {
      return (uWeight * 0.5).roundToDouble();
    }
    return uWeight;
  }

  double get tonnage => setsList.fold(0.0, (s, x) => s + (effectiveSetWeight(x) * x.reps));

  static double calcOneRmEpley(double weight, double reps) {
    if (weight <= 0 || reps <= 0) return 0.0;
    if (reps <= 1.0) return weight;
    return weight * (1.0 + reps / 30.0);
  }

  WorkoutSet? get bestOneRmSet {
    WorkoutSet? best;
    double bestVal = 0.0;
    for (final s in setsList) {
      if (s.weight > 0 && s.reps > 0) {
        final v = calcOneRmEpley(s.weight, s.reps);
        if (v > bestVal) {
          bestVal = v;
          best = s;
        }
      }
    }
    return best;
  }

  double get bestOneRm {
    final b = bestOneRmSet;
    if (b == null) return 0.0;
    return calcOneRmEpley(b.weight, b.reps);
  }

  String get setsSummary => setsList.map((s) {
        if (s.weight <= 0) return '${s.repsStr} (св)';
        return '${s.weightStr}/${s.repsStr}';
      }).join(' • ');

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'exercise': exercise,
        'setsList': setsList.map((s) => s.toJson()).toList(),
        'notes': notes,
        'updatedAt': updatedAt,
      };

  factory WorkoutItem.fromJson(Map<String, dynamic> m) {
    List<WorkoutSet> list = [];
    if (m['setsList'] is List) {
      list = (m['setsList'] as List)
          .map((e) => WorkoutSet.fromJson(e as Map<String, dynamic>))
          .toList();
    } else {
      final c = (m['sets'] as num?)?.toInt() ?? 1;
      final r = (m['reps'] as num?)?.toDouble() ?? 10.0;
      final w = (m['weight'] as num?)?.toDouble() ?? 0.0;
      list = List.generate(c, (_) => WorkoutSet(weight: w, reps: r));
    }
    final idVal = (m['id'] as num).toInt();
    return WorkoutItem(
      id: idVal,
      date: m['date'] as String,
      exercise: m['exercise'] as String,
      setsList: list,
      notes: (m['notes'] as String?) ?? '',
      updatedAt: (m['updatedAt'] as num?)?.toInt() ?? idVal,
    );
  }
}

class FoodCatalogItem {
  final int id;
  final String name;
  final double cal, p, f, c;
  final bool isFavorite;

  const FoodCatalogItem({
    required this.id,
    required this.name,
    required this.cal,
    required this.p,
    required this.f,
    required this.c,
    this.isFavorite = false,
  });

  FoodCatalogItem copyWith({bool? isFavorite}) => FoodCatalogItem(
        id: id,
        name: name,
        cal: cal,
        p: p,
        f: f,
        c: c,
        isFavorite: isFavorite ?? this.isFavorite,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'cal': cal,
        'p': p,
        'f': f,
        'c': c,
        'isFavorite': isFavorite,
      };

  factory FoodCatalogItem.fromJson(Map<String, dynamic> m) => FoodCatalogItem(
        id: (m['id'] as num?)?.toInt() ?? DateTime.now().microsecondsSinceEpoch,
        name: m['name'] as String,
        cal: (m['cal'] as num).toDouble(),
        p: (m['p'] as num).toDouble(),
        f: (m['f'] as num).toDouble(),
        c: (m['c'] as num).toDouble(),
        isFavorite: (m['isFavorite'] as bool?) ?? false,
      );
}

class FoodLogEntry {
  final int id;
  final String date, foodName;
  final double grams, calories, protein, fat, carbs;

  FoodLogEntry({
    required this.id,
    required this.date,
    required this.foodName,
    required this.grams,
    required this.calories,
    required this.protein,
    required this.fat,
    required this.carbs,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'foodName': foodName,
        'grams': grams,
        'calories': calories,
        'protein': protein,
        'fat': fat,
        'carbs': carbs,
      };

  factory FoodLogEntry.fromJson(Map<String, dynamic> m) => FoodLogEntry(
        id: (m['id'] as num).toInt(),
        date: m['date'] as String,
        foodName: m['foodName'] as String,
        grams: (m['grams'] as num).toDouble(),
        calories: (m['calories'] as num).toDouble(),
        protein: (m['protein'] as num).toDouble(),
        fat: (m['fat'] as num).toDouble(),
        carbs: (m['carbs'] as num).toDouble(),
      );
}

// ==================== ЛОКАЛЬНОЕ ХРАНИЛИЩЕ ====================

class LocalStore {
  static final LocalStore instance = LocalStore._();
  LocalStore._();

  bool isDark = true;
  bool calCollapsed = false;
  int themeColorValue = 0xFF00E676;
  bool soundEnabled = true;
  int timerTone = 0;
  double soundVolume = 1.0;

  List<String> dayLabelPresets = [
    'Верх',
    'Низ',
    'Грудь + Трицепс',
    'Спина + Бицепс',
    'Ноги + Плечи',
    'Фулбоди',
    'Руки / Плечи',
    'Кардио / Пресс',
  ];

  String? activeTimerExercise;
  int? activeTimerStartMs;
  bool timerBeepedAt3Min = false;
  bool timerBeepedAt4Min = false;

  void startRestTimer(String exercise) {
    activeTimerExercise = exercise;
    activeTimerStartMs = DateTime.now().millisecondsSinceEpoch;
    timerBeepedAt3Min = false;
    timerBeepedAt4Min = false;
  }

  void clearRestTimer() {
    activeTimerExercise = null;
    activeTimerStartMs = null;
    timerBeepedAt3Min = false;
    timerBeepedAt4Min = false;
  }

  WorkoutItem? getLastWorkoutForExercise(String exerciseName, {int? excludeId}) {
    final q = exerciseName.trim().toLowerCase();
    if (q.isEmpty) return null;
    final matches = workouts.where((w) {
      if (excludeId != null && w.id == excludeId) return false;
      return w.exercise.trim().toLowerCase() == q && w.setsList.isNotEmpty;
    }).toList();
    if (matches.isEmpty) return null;
    matches.sort((a, b) {
      final cmp = b.date.compareTo(a.date);
      if (cmp != 0) return cmp;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return matches.first;
  }

  void toggleFoodFavorite(int id) {
    final idx = catalogFoods.indexWhere((x) => x.id == id);
    if (idx != -1) {
      final item = catalogFoods[idx];
      catalogFoods[idx] = item.copyWith(isFavorite: !item.isFavorite);
      save();
    }
  }

  double userWeight = 75;
  double userHeight = 180;
  int userAge = 20;
  bool isMale = true;
  String goal = 'gain';
  String activity = 'every_other_day';

  double targetCal = 2650;
  double targetP = 150;
  double targetF = 75;
  double targetC = 340;

  List<WorkoutItem> workouts = [];
  Map<String, String> dayLabels = {};
  List<FoodLogEntry> foodLogs = [];
  List<FoodCatalogItem> catalogFoods = [];
  Set<String> deletedSeedNames = {};

  List<String> quickExercises = [
    'Платформа ногами',
    'Подтягивания',
    'Тяга верхнего блока',
    'Жим гантелей',
    'Подъём на бицепс',
    'Отжимания на брусьях',
  ];

  static const List<Map<String, dynamic>> defaultCatalogRaw = [
    // Картофель
    {'name': 'Картофель отварной (сваренный)', 'cal': 82.0, 'p': 2.0, 'f': 0.4, 'c': 16.7},
    {'name': 'Картофель запечённый в духовке', 'cal': 93.0, 'p': 2.5, 'f': 0.5, 'c': 19.5},
    {'name': 'Картофель жареный', 'cal': 192.0, 'p': 2.8, 'f': 9.5, 'c': 24.0},
    {'name': 'Картофельное пюре (с молоком и маслом)', 'cal': 106.0, 'p': 2.1, 'f': 4.2, 'c': 14.8},
    {'name': 'Картофель фри', 'cal': 275.0, 'p': 3.4, 'f': 14.0, 'c': 34.0},
    // Крупы и макароны (готовые и сухие)
    {'name': 'Гречка отварная (на воде)', 'cal': 110.0, 'p': 4.2, 'f': 1.1, 'c': 21.3},
    {'name': 'Гречневая крупа (сухая)', 'cal': 343.0, 'p': 12.6, 'f': 3.3, 'c': 68.0},
    {'name': 'Рис белый отварной', 'cal': 116.0, 'p': 2.2, 'f': 0.5, 'c': 24.9},
    {'name': 'Рис бурый отварной', 'cal': 112.0, 'p': 2.6, 'f': 0.9, 'c': 23.5},
    {'name': 'Рис (сухой)', 'cal': 365.0, 'p': 7.1, 'f': 0.7, 'c': 79.0},
    {'name': 'Макароны отварные', 'cal': 112.0, 'p': 3.5, 'f': 0.4, 'c': 23.2},
    {'name': 'Макароны с сыром', 'cal': 165.0, 'p': 6.8, 'f': 5.2, 'c': 22.8},
    {'name': 'Макароны по-флотски', 'cal': 185.0, 'p': 8.5, 'f': 7.8, 'c': 20.2},
    {'name': 'Макароны (сухие)', 'cal': 344.0, 'p': 12.5, 'f': 1.5, 'c': 70.5},
    {'name': 'Овсяная каша на молоке', 'cal': 102.0, 'p': 3.2, 'f': 3.2, 'c': 14.2},
    {'name': 'Овсяная каша на воде', 'cal': 88.0, 'p': 3.0, 'f': 1.7, 'c': 15.0},
    {'name': 'Овсяные хлопья (сухие)', 'cal': 352.0, 'p': 12.3, 'f': 6.2, 'c': 61.8},
    // Мясо, птица и вторые блюда
    {'name': 'Куриная грудка (отварная / в духовке)', 'cal': 137.0, 'p': 29.8, 'f': 1.8, 'c': 0.5},
    {'name': 'Куриная грудка (жареная)', 'cal': 165.0, 'p': 28.0, 'f': 5.5, 'c': 0.5},
    {'name': 'Куриная грудка (филе сырое)', 'cal': 113.0, 'p': 23.6, 'f': 1.9, 'c': 0.4},
    {'name': 'Куриное бедро / голень (в духовке)', 'cal': 185.0, 'p': 24.0, 'f': 9.8, 'c': 0.0},
    {'name': 'Котлеты куриные', 'cal': 160.0, 'p': 18.5, 'f': 7.5, 'c': 4.5},
    {'name': 'Котлеты домашние (свинина/говядина)', 'cal': 220.0, 'p': 15.5, 'f': 14.5, 'c': 6.8},
    {'name': 'Индейка (филе готовое)', 'cal': 115.0, 'p': 25.0, 'f': 1.2, 'c': 0.0},
    {'name': 'Говядина тушёная / отварная', 'cal': 175.0, 'p': 25.8, 'f': 7.6, 'c': 0.0},
    {'name': 'Свинина нежирная (жареная / в духовке)', 'cal': 242.0, 'p': 25.0, 'f': 15.5, 'c': 0.0},
    {'name': 'Плов с курицей', 'cal': 165.0, 'p': 9.5, 'f': 5.8, 'c': 18.8},
    {'name': 'Плов с говядиной / свининой', 'cal': 195.0, 'p': 8.5, 'f': 8.8, 'c': 20.4},
    {'name': 'Пельмени отварные', 'cal': 245.0, 'p': 11.5, 'f': 11.0, 'c': 25.0},
    {'name': 'Сосиски молочные', 'cal': 260.0, 'p': 11.0, 'f': 23.0, 'c': 1.5},
    {'name': 'Колбаса варёная (Докторская)', 'cal': 257.0, 'p': 12.8, 'f': 22.2, 'c': 1.5},
    // Рыба
    {'name': 'Минтай / Белая рыба (в духовке/на пару)', 'cal': 85.0, 'p': 18.5, 'f': 1.0, 'c': 0.0},
    {'name': 'Лосось / Сёмга', 'cal': 208.0, 'p': 20.4, 'f': 13.4, 'c': 0.0},
    {'name': 'Тунец консервированный в собств. соку', 'cal': 96.0, 'p': 21.0, 'f': 1.2, 'c': 0.0},
    // Яйца и молочка
    {'name': 'Яйцо куриное варёное (1 шт ≈ 55 г)', 'cal': 157.0, 'p': 12.7, 'f': 11.5, 'c': 0.7},
    {'name': 'Яичница / Омлет', 'cal': 185.0, 'p': 12.5, 'f': 14.5, 'c': 1.0},
    {'name': 'Творог 5%', 'cal': 121.0, 'p': 17.2, 'f': 5.0, 'c': 1.8},
    {'name': 'Творог 9%', 'cal': 159.0, 'p': 16.7, 'f': 9.0, 'c': 2.0},
    {'name': 'Творог обезжиренный 0%', 'cal': 71.0, 'p': 16.5, 'f': 0.0, 'c': 1.3},
    {'name': 'Сырники жареные', 'cal': 220.0, 'p': 14.5, 'f': 9.5, 'c': 19.0},
    {'name': 'Сыр твёрдый (Российский / Гауда)', 'cal': 356.0, 'p': 24.9, 'f': 27.4, 'c': 0.0},
    {'name': 'Сыр Моцарелла', 'cal': 280.0, 'p': 22.0, 'f': 22.0, 'c': 1.0},
    {'name': 'Сметана 15%', 'cal': 160.0, 'p': 2.6, 'f': 15.0, 'c': 3.6},
    {'name': 'Молоко 2.5%', 'cal': 52.0, 'p': 2.8, 'f': 2.5, 'c': 4.7},
    {'name': 'Кефир 2.5%', 'cal': 53.0, 'p': 3.0, 'f': 2.5, 'c': 4.0},
    {'name': 'Йогурт греческий натуральный', 'cal': 66.0, 'p': 8.0, 'f': 2.0, 'c': 4.0},
    // Супы, салаты, хлеб и перекусы
    {'name': 'Борщ с мясом', 'cal': 58.0, 'p': 3.8, 'f': 2.8, 'c': 4.5},
    {'name': 'Суп куриный с лапшой', 'cal': 45.0, 'p': 3.2, 'f': 1.5, 'c': 4.6},
    {'name': 'Салат овощной (огурцы/помидоры с маслом)', 'cal': 55.0, 'p': 0.9, 'f': 4.2, 'c': 3.4},
    {'name': 'Хлеб белый пшеничный', 'cal': 242.0, 'p': 8.1, 'f': 1.0, 'c': 48.8},
    {'name': 'Хлеб чёрный ржаной', 'cal': 214.0, 'p': 6.6, 'f': 1.2, 'c': 43.4},
    {'name': 'Лаваш тонкий', 'cal': 236.0, 'p': 7.9, 'f': 1.0, 'c': 47.9},
    {'name': 'Банан', 'cal': 89.0, 'p': 1.1, 'f': 0.3, 'c': 22.8},
    {'name': 'Яблоко', 'cal': 47.0, 'p': 0.4, 'f': 0.4, 'c': 9.8},
    {'name': 'Огурцы свежие', 'cal': 15.0, 'p': 0.8, 'f': 0.1, 'c': 2.8},
    {'name': 'Помидоры свежие', 'cal': 20.0, 'p': 1.1, 'f': 0.2, 'c': 3.7},
    {'name': 'Шаурма с курицей', 'cal': 215.0, 'p': 11.2, 'f': 10.5, 'c': 19.0},
    {'name': 'Чизбургер / Бургер', 'cal': 255.0, 'p': 13.0, 'f': 10.0, 'c': 28.0},
    {'name': 'Наггетсы куриные', 'cal': 260.0, 'p': 14.5, 'f': 15.0, 'c': 16.5},
    {'name': 'Арахисовая паста', 'cal': 588.0, 'p': 25.0, 'f': 50.0, 'c': 20.0},
    {'name': 'Миндаль / Орехи', 'cal': 579.0, 'p': 21.2, 'f': 49.9, 'c': 21.6},
    {'name': 'Масло сливочное 82.5%', 'cal': 748.0, 'p': 0.6, 'f': 82.5, 'c': 0.8},
    {'name': 'Масло подсолнечное / оливковое', 'cal': 884.0, 'p': 0.0, 'f': 100.0, 'c': 0.0},
    {'name': 'Сывороточный протеин (концентрат)', 'cal': 390.0, 'p': 78.0, 'f': 6.5, 'c': 5.0},
  ];

  void _syncCatalogWithSeed() {
    final existingNames = catalogFoods.map((e) => e.name.toLowerCase()).toSet();
    int nextId = DateTime.now().millisecondsSinceEpoch;
    for (final raw in defaultCatalogRaw) {
      final name = raw['name'] as String;
      if (!existingNames.contains(name.toLowerCase()) &&
          !deletedSeedNames.contains(name.toLowerCase())) {
        catalogFoods.add(FoodCatalogItem(
          id: nextId++,
          name: name,
          cal: (raw['cal'] as num).toDouble(),
          p: (raw['p'] as num).toDouble(),
          f: (raw['f'] as num).toDouble(),
          c: (raw['c'] as num).toDouble(),
        ));
      }
    }
  }

  void recalculateMacros() {
    final bmr = 10 * userWeight + 6.25 * userHeight - 5 * userAge + (isMale ? 5 : -161);
    double mult = 1.55;
    if (activity == 'none') mult = 1.2;
    if (activity == 'light') mult = 1.375;
    if (activity == 'every_other_day') mult = 1.55;
    if (activity == 'daily') mult = 1.725;

    final tdee = bmr * mult;
    if (goal == 'loss') {
      targetCal = (tdee * 0.85).roundToDouble();
      targetP = (userWeight * 2.1).roundToDouble();
      targetF = (userWeight * 0.9).roundToDouble();
    } else if (goal == 'maintain') {
      targetCal = tdee.roundToDouble();
      targetP = (userWeight * 1.8).roundToDouble();
      targetF = (userWeight * 1.0).roundToDouble();
    } else {
      targetCal = (tdee * 1.15).roundToDouble();
      targetP = (userWeight * 2.0).roundToDouble();
      targetF = (userWeight * 1.0).roundToDouble();
    }
    final remCal = targetCal - (targetP * 4 + targetF * 9);
    targetC = (remCal > 200 ? remCal / 4 : 50).roundToDouble();
  }

  String get goalTitle {
    if (goal == 'loss') return 'Похудение (-15%)';
    if (goal == 'maintain') return 'Поддержание веса';
    return 'Набор мышечной массы (+15%)';
  }

  String get activityTitle {
    if (activity == 'none') return 'Без тренировок';
    if (activity == 'light') return '1–2 раза в нед.';
    if (activity == 'every_other_day') return 'Через день';
    return 'Каждый день';
  }

  Future<File> _getFile() async {
    try {
      final dir = Directory('${Directory.systemTemp.parent.path}/sumday_store');
      if (!await dir.exists()) await dir.create(recursive: true);
      return File('${dir.path}/sumday_db.json');
    } catch (_) {
      return File('${Directory.systemTemp.path}/sumday_db.json');
    }
  }

  Future<void> createSafetyRollback() async {
    try {
      final snap = exportJsonString();
      final dir = Directory('${Directory.systemTemp.parent.path}/sumday_store');
      if (!await dir.exists()) await dir.create(recursive: true);
      final f = File('${dir.path}/sumday_rollback.json');
      await f.writeAsString(snap, flush: true);
    } catch (_) {}
  }

  bool hasSafetyRollback() {
    try {
      final f = File('${Directory.systemTemp.parent.path}/sumday_store/sumday_rollback.json');
      return f.existsSync() && f.lengthSync() > 10;
    } catch (_) {
      return false;
    }
  }

  bool restoreSafetyRollback() {
    try {
      final f = File('${Directory.systemTemp.parent.path}/sumday_store/sumday_rollback.json');
      if (f.existsSync()) {
        final content = f.readAsStringSync();
        applyJsonString(content, saveAfter: true);
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> load() async {
    try {
      final file = await _getFile();
      if (await file.exists()) {
        final raw = await file.readAsString();
        applyJsonString(raw, saveAfter: false);
      } else {
        // Check if autobackup exists
        final autoFile = File('${file.parent.path}/sumday_autobackup.json');
        if (await autoFile.exists()) {
          final raw = await autoFile.readAsString();
          applyJsonString(raw, saveAfter: false);
        } else {
          recalculateMacros();
        }
      }
    } catch (_) {}
    _syncCatalogWithSeed();
  }

  void applyJsonString(String raw, {bool saveAfter = true}) {
    final data = json.decode(raw) as Map<String, dynamic>;
    isDark = (data['isDark'] as bool?) ?? true;
    calCollapsed = (data['calCollapsed'] as bool?) ?? false;
    userWeight = (data['userWeight'] as num?)?.toDouble() ?? 75;
    userHeight = (data['userHeight'] as num?)?.toDouble() ?? 180;
    userAge = (data['userAge'] as num?)?.toInt() ?? 20;
    isMale = (data['isMale'] as bool?) ?? true;
    goal = (data['goal'] as String?) ?? 'gain';
    activity = (data['activity'] as String?) ?? 'every_other_day';
    targetCal = (data['targetCal'] as num?)?.toDouble() ?? 2650;
    targetP = (data['targetP'] as num?)?.toDouble() ?? 150;
    targetF = (data['targetF'] as num?)?.toDouble() ?? 75;
    targetC = (data['targetC'] as num?)?.toDouble() ?? 340;
    themeColorValue = (data['themeColorValue'] as num?)?.toInt() ?? 0xFF00E676;
    soundEnabled = (data['soundEnabled'] as bool?) ?? true;
    timerTone = (data['timerTone'] as num?)?.toInt() ?? 0;
    soundVolume = (data['soundVolume'] as num?)?.toDouble() ?? 1.0;
    if (data['dayLabelPresets'] is List) {
      dayLabelPresets = (data['dayLabelPresets'] as List).map((e) => e.toString()).toList();
    }
    activeTimerExercise = data['activeTimerExercise'] as String?;
    activeTimerStartMs = (data['activeTimerStartMs'] as num?)?.toInt();
    timerBeepedAt3Min = (data['timerBeepedAt3Min'] as bool?) ?? false;
    timerBeepedAt4Min = (data['timerBeepedAt4Min'] as bool?) ?? false;

    if (data['workouts'] is List) {
      workouts = (data['workouts'] as List)
          .map((e) => WorkoutItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    if (data['dayLabels'] is Map) {
      dayLabels = (data['dayLabels'] as Map).map(
        (k, v) => MapEntry(k.toString(), v.toString()),
      );
    }
    if (data['foodLogs'] is List) {
      foodLogs = (data['foodLogs'] as List)
          .map((e) => FoodLogEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    if (data['catalogFoods'] is List) {
      catalogFoods = (data['catalogFoods'] as List)
          .map((e) => FoodCatalogItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } else if (data['customFoods'] is List) {
      catalogFoods = (data['customFoods'] as List)
          .map((e) => FoodCatalogItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    if (data['deletedSeedNames'] is List) {
      deletedSeedNames = (data['deletedSeedNames'] as List)
          .map((e) => e.toString().toLowerCase())
          .toSet();
    }
    if (data['quickExercises'] is List) {
      quickExercises =
          (data['quickExercises'] as List).map((e) => e.toString()).toList();
    }
    _syncCatalogWithSeed();
    if (saveAfter) save();
  }

  String exportJsonString() {
    return json.encode({
      'isDark': isDark,
      'calCollapsed': calCollapsed,
      'userWeight': userWeight,
      'userHeight': userHeight,
      'userAge': userAge,
      'isMale': isMale,
      'goal': goal,
      'activity': activity,
      'targetCal': targetCal,
      'targetP': targetP,
      'targetF': targetF,
      'targetC': targetC,
      'themeColorValue': themeColorValue,
      'soundEnabled': soundEnabled,
      'timerTone': timerTone,
      'soundVolume': soundVolume,
      'dayLabelPresets': dayLabelPresets,
      'activeTimerExercise': activeTimerExercise,
      'activeTimerStartMs': activeTimerStartMs,
      'timerBeepedAt3Min': timerBeepedAt3Min,
      'timerBeepedAt4Min': timerBeepedAt4Min,
      'workouts': workouts.map((e) => e.toJson()).toList(),
      'dayLabels': dayLabels,
      'foodLogs': foodLogs.map((e) => e.toJson()).toList(),
      'catalogFoods': catalogFoods.map((e) => e.toJson()).toList(),
      'deletedSeedNames': deletedSeedNames.toList(),
      'quickExercises': quickExercises,
    });
  }

  Future<void> save() async {
    try {
      final file = await _getFile();
      final jsonStr = exportJsonString();
      await file.writeAsString(jsonStr, flush: true);
      try {
        final autoFile = File('${file.parent.path}/sumday_autobackup.json');
        await autoFile.writeAsString(jsonStr, flush: true);
      } catch (_) {}
    } catch (_) {}
  }

  List<FoodCatalogItem> searchCatalog(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return List.from(catalogFoods);
    return catalogFoods.where((i) => i.name.toLowerCase().contains(q)).toList();
  }

  static String formatDate(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  static String formatClockTime(int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

// ==================== КОРНЕВОЙ ВИДЖЕТ SUMDAY ====================

class SumdayApp extends StatefulWidget {
  const SumdayApp({super.key});
  @override
  State<SumdayApp> createState() => _SumdayAppState();
}

class _SumdayAppState extends State<SumdayApp> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    NotificationService.requestPermission();
    LocalStore.instance.load().then((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sumday',
      debugShowCheckedModeBanner: false,
      themeMode: LocalStore.instance.isDark ? ThemeMode.dark : ThemeMode.light,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Color(LocalStore.instance.themeColorValue),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Color(LocalStore.instance.themeColorValue),
        brightness: Brightness.dark,
      ),
      home: _ready
          ? MainShell(onUpdate: () => setState(() {}))
          : const Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }
}

class MainShell extends StatefulWidget {
  final VoidCallback onUpdate;
  const MainShell({super.key, required this.onUpdate});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tabIndex = 0;
  Timer? _shellTicker;
  int? _lastNotifStartMs;
  int _lastNotifPhase = -1;

  @override
  void initState() {
    super.initState();
    // Тикер для отслеживания таймера отдыха (сигнал на 3:00, повтор на 4:00, скрытие на 5:00)
    _shellTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      final store = LocalStore.instance;
      final startMs = store.activeTimerStartMs;
      if (startMs != null) {
        final diffSec =
            ((DateTime.now().millisecondsSinceEpoch - startMs) / 1000).floor();
        final exName = store.activeTimerExercise != null && store.activeTimerExercise!.isNotEmpty
            ? store.activeTimerExercise!
            : 'Подход';

        if (diffSec >= 300) {
          store.clearRestTimer();
          store.save();
          _lastNotifStartMs = null;
          _lastNotifPhase = -1;
          NotificationService.cancelNotification();
          if (mounted) setState(() {});
          return;
        }

        final int phase = diffSec < 180 ? 0 : (diffSec < 240 ? 1 : 2);

        // Обновляем системное уведомление только при старте или смене фазы:
        // секундомер тикает нативно в Android Chronometer без отставания текста!
        if (_lastNotifStartMs != startMs || _lastNotifPhase != phase) {
          _lastNotifStartMs = startMs;
          _lastNotifPhase = phase;
          final targetClock = LocalStore.formatClockTime(startMs + 180000);

          if (phase == 0) {
            NotificationService.updateTimerNotification(
              title: 'Отдых • $exName',
              text: 'Подход в $targetClock (цель 03:00) • Нажми, чтобы открыть',
              progress: diffSec,
              max: 180,
              isAlert: false,
              startMs: startMs,
              exercise: exName,
              tone: store.timerTone,
              volume: store.soundVolume,
              soundEnabled: store.soundEnabled,
            );
          } else if (phase == 1) {
            final shouldAlert = !store.timerBeepedAt3Min;
            if (shouldAlert) {
              store.timerBeepedAt3Min = true;
              store.save();
            }
            NotificationService.updateTimerNotification(
              title: '🔔 Пора на подход! ($exName)',
              text: 'Прошло 3 мин • Нажми, чтобы вернуться в зал',
              progress: diffSec,
              max: 300,
              isAlert: shouldAlert,
              startMs: startMs,
              exercise: exName,
              tone: store.timerTone,
              volume: store.soundVolume,
              soundEnabled: store.soundEnabled,
            );
          } else {
            final shouldAlert = !store.timerBeepedAt4Min;
            if (shouldAlert) {
              store.timerBeepedAt4Min = true;
              store.save();
            }
            NotificationService.updateTimerNotification(
              title: '🔔 Пора на подход! ($exName)',
              text: 'Прошло 4 мин (повтор) • Нажми, чтобы открыть',
              progress: diffSec,
              max: 300,
              isAlert: shouldAlert,
              startMs: startMs,
              exercise: exName,
              tone: store.timerTone,
              volume: store.soundVolume,
              soundEnabled: store.soundEnabled,
            );
          }
        }
        if (mounted) setState(() {});
      } else {
        _lastNotifStartMs = null;
        _lastNotifPhase = -1;
      }
    });
  }

  @override
  void dispose() {
    _shellTicker?.cancel();
    super.dispose();
  }

  Future<void> _openAnalyticsSheet() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AnalyticsSheet(
        onOpenCharts: (initialEx) => _openChartsSheet(initialEx),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openChartsSheet([String? initialExercise]) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => WorkoutChartsSheet(initialExercise: initialExercise),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openGoalCalcSheet() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const GoalCalculatorSheet(),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openColorPickerDialog() async {
    const colors = [
      {'name': 'Изумруд', 'val': 0xFF00E676},
      {'name': 'Зелёный', 'val': 0xFF00C853},
      {'name': 'Лайм', 'val': 0xFF76FF03},
      {'name': 'Бирюза', 'val': 0xFF00E5FF},
      {'name': 'Сапфир', 'val': 0xFF2979FF},
      {'name': 'Индиго', 'val': 0xFF7C4DFF},
      {'name': 'Пурпур', 'val': 0xFFD500F9},
      {'name': 'Рубин', 'val': 0xFFFF1744},
      {'name': 'Оранжевый', 'val': 0xFFFF6D00},
      {'name': 'Янтарь', 'val': 0xFFFFAB00},
    ];

    await showDialog(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: const Text('Цвет оформления'),
          content: SizedBox(
            width: double.maxFinite,
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: colors.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: 52,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemBuilder: (_, i) {
                final c = colors[i];
                final val = c['val'] as int;
                final name = c['name'] as String;
                final col = Color(val);
                final isSel = LocalStore.instance.themeColorValue == val;
                final checkDark = col.computeLuminance() > 0.45;
                return InkWell(
                  onTap: () {
                    LocalStore.instance.themeColorValue = val;
                    LocalStore.instance.save();
                    widget.onUpdate();
                    Navigator.pop(ctx);
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: isSel
                          ? col.withOpacity(0.18)
                          : cs.surfaceContainerHighest.withOpacity(0.45),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSel ? col : cs.outlineVariant.withOpacity(0.4),
                        width: isSel ? 2.0 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: col,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSel ? Colors.white : Colors.black26,
                              width: isSel ? 2.0 : 1.0,
                            ),
                          ),
                          child: isSel
                              ? Icon(
                                  Icons.check,
                                  color: checkDark ? Colors.black : Colors.white,
                                  size: 16,
                                )
                              : null,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Закрыть')),
          ],
        );
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _openSoundSettingsDialog() async {
    final store = LocalStore.instance;
    int tempTone = store.timerTone;
    double tempVol = store.soundVolume;
    bool tempEnabled = store.soundEnabled;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Звук и таймер отдыха'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Звуковой сигнал таймера'),
                  subtitle: const Text('Звук на 3:00 отдыха между подходами'),
                  value: tempEnabled,
                  onChanged: (v) => setDlgState(() => tempEnabled = v),
                ),
                const Divider(),
                Text(
                  'Громкость сигнала: ${(tempVol * 100).toInt()}%',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                Slider(
                  value: tempVol,
                  min: 0.1,
                  max: 1.0,
                  divisions: 9,
                  label: '${(tempVol * 100).toInt()}%',
                  onChanged: tempEnabled
                      ? (v) => setDlgState(() => tempVol = v)
                      : null,
                ),
                const Divider(),
                const Text(
                  'Выбор мелодии / тона сигнала:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 6),
                ...List.generate(SoundService.toneNames.length, (idx) {
                  return RadioListTile<int>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(SoundService.toneNames[idx], style: const TextStyle(fontSize: 13)),
                    value: idx,
                    groupValue: tempTone,
                    onChanged: tempEnabled
                        ? (v) => setDlgState(() => tempTone = v ?? 0)
                        : null,
                  );
                }),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    SoundService.playTimerBeep(toneIndex: tempTone, volume: tempVol, force: true);
                  },
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Проверить сигнал'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            FilledButton(
              onPressed: () {
                store.soundEnabled = tempEnabled;
                store.soundVolume = tempVol;
                store.timerTone = tempTone;
                store.save();
                Navigator.pop(ctx);
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

    Future<void> _openBackupDialog() async {
    final store = LocalStore.instance;
    String? statusMsg;
    bool isError = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.folder_zip_outlined, color: Colors.green),
              SizedBox(width: 8),
              Text('Резервная копия', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '1. Папка «Загрузки» телефона',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 3),
                const Text(
                  'Файл sumday_backup.json сохраняется в Загрузки (виден в Samsung «Мои файлы»).',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () async {
                    final jsonStr = store.exportJsonString();
                    final path = await BackupService.saveToDownloads(jsonStr);
                    // Also save local internal copy
                    try {
                      final localF = File('${Directory.systemTemp.parent.path}/sumday_store/sumday_backup.json');
                      localF.parent.createSync(recursive: true);
                      localF.writeAsStringSync(jsonStr, flush: true);
                    } catch (_) {}

                    setDlgState(() {
                      isError = false;
                      statusMsg = path != null
                          ? '✓ Файл sumday_backup.json успешно сохранён в Загрузки!'
                          : '✓ Резервная копия базы успешно сохранена!';
                    });
                  },
                  icon: const Icon(Icons.file_download),
                  label: const Text('Сохранить файл в Загрузки'),
                ),
                const SizedBox(height: 6),
                // Кнопка 1: Открыть стандартный системный проводник Android
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
                  ),
                  onPressed: () async {
                    final raw = await BackupService.pickAndReadBackupFile();
                    if (raw != null && raw.isNotEmpty) {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: const Row(
                            children: [
                              Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 26),
                              SizedBox(width: 8),
                              Expanded(child: Text('Заменить базу?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                            ],
                          ),
                          content: const Text(
                            'Внимание: текущие данные будут заменены записями из выбранного файла.\n\nПеред заменой автоматически сохранится снимок безопасности (Rollback).',
                            style: TextStyle(fontSize: 13),
                          ),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('Заменить базу'),
                            ),
                          ],
                        ),
                      );
                      if (confirm != true) return;
                      try {
                        await store.createSafetyRollback();
                        store.applyJsonString(raw);
                        widget.onUpdate();
                        setDlgState(() {
                          isError = false;
                          statusMsg = '✓ База успешно восстановлена из выбранного файла!';
                        });
                        return;
                      } catch (_) {
                        setDlgState(() {
                          isError = true;
                          statusMsg = 'Ошибка: выбранный файл не является базой Sumday.';
                        });
                      }
                    }
                  },
                  icon: const Icon(Icons.file_open_rounded, size: 18),
                  label: const Text('📁 Выбрать файл бэкапа (.json)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ),
                const SizedBox(height: 6),

                
                OutlinedButton.icon(
                  onPressed: () async {
                    String? raw = await BackupService.readFromDownloads();
                    if (raw == null || raw.isEmpty) {
                      try {
                        final localF = File('${Directory.systemTemp.parent.path}/sumday_store/sumday_backup.json');
                        if (localF.existsSync()) {
                          raw = localF.readAsStringSync();
                        }
                      } catch (_) {}
                    }
                    if (raw != null && raw.isNotEmpty) {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: const Row(
                            children: [
                              Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 26),
                              SizedBox(width: 8),
                              Expanded(child: Text('Заменить базу?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                            ],
                          ),
                          content: const Text(
                            'Внимание: текущие данные будут заменены данными из sumday_backup.json.\n\nПеред заменой автоматически сохранится снимок безопасности (Rollback), чтобы вы могли отменить действие в любой момент.',
                            style: TextStyle(fontSize: 13),
                          ),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('Заменить базу'),
                            ),
                          ],
                        ),
                      );
                      if (confirm != true) return;
                      try {
                        await store.createSafetyRollback();
                        store.applyJsonString(raw);
                        widget.onUpdate();
                        setDlgState(() {
                          isError = false;
                          statusMsg = '✓ База успешно восстановлена из sumday_backup.json!';
                        });
                        return;
                      } catch (_) {}
                    }
                    setDlgState(() {
                      isError = true;
                      statusMsg = 'Файл sumday_backup.json не найден в Загрузках.\nВы можете вставить текст базы ниже!';
                    });
                  },
                  icon: const Icon(Icons.file_upload),
                  label: const Text('Загрузить из Загрузок'),
                ),
                if (store.hasSafetyRollback()) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.orangeAccent,
                      side: const BorderSide(color: Colors.orangeAccent),
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    ),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: const Text('Откатить последнее восстановление?'),
                          content: const Text('Вернуть состояние тренировок и питания, которое было до последней загрузки базы?'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
                            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Вернуть')),
                          ],
                        ),
                      );
                      if (ok == true) {
                        if (store.restoreSafetyRollback()) {
                          widget.onUpdate();
                          setDlgState(() {
                            isError = false;
                            statusMsg = '✓ Состояние успешно возвращено из снимка безопасности!';
                          });
                        }
                      }
                    },
                    icon: const Icon(Icons.undo, size: 16),
                    label: const Text('↩ Откатить последнее восстановление', style: TextStyle(fontSize: 11)),
                  ),
                ],
                const SizedBox(height: 12),
                const Divider(),
                const Text(
                  '2. Буфер обмена (100% мгновенно)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 3),
                const Text(
                  'Скопируйте текст базы для отправки в Telegram/заметки или восстановите в 1 клик.',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                        ),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: store.exportJsonString()));
                          setDlgState(() {
                            isError = false;
                            statusMsg = '✓ Вся база скопирована в буфер обмена!';
                          });
                        },
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.copy, size: 14),
                            SizedBox(width: 4),
                            Text('Копировать', style: TextStyle(fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                        ),
                        onPressed: () async {
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          final text = data?.text?.trim() ?? '';
                          if (text.isEmpty) {
                            setDlgState(() {
                              isError = true;
                              statusMsg = 'Буфер обмена пуст! Сначала скопируйте JSON базы.';
                            });
                            return;
                          }
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: const Row(
                                children: [
                                  Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 26),
                                  SizedBox(width: 8),
                                  Expanded(child: Text('Заменить базу?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                                ],
                              ),
                              content: const Text(
                                'Внимание: все текущие данные будут заменены текстом из буфера.\n\nПеред заменой автоматически сохранится снимок безопасности (Rollback).',
                                style: TextStyle(fontSize: 13),
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
                                FilledButton(
                                  style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
                                  onPressed: () => Navigator.pop(c, true),
                                  child: const Text('Заменить базу'),
                                ),
                              ],
                            ),
                          );
                          if (confirm != true) return;
                          try {
                            await store.createSafetyRollback();
                            store.applyJsonString(text);
                            widget.onUpdate();
                            setDlgState(() {
                              isError = false;
                              statusMsg = '✓ База успешно восстановлена из буфера!';
                            });
                          } catch (_) {
                            setDlgState(() {
                              isError = true;
                              statusMsg = 'Ошибка: текст в буфере не является базой Sumday.';
                            });
                          }
                        },
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.paste, size: 14),
                            SizedBox(width: 4),
                            Text('Вставить', style: TextStyle(fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (statusMsg != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isError ? Colors.red.withOpacity(0.12) : Colors.green.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isError ? Colors.redAccent : Colors.green,
                      ),
                    ),
                    child: Text(
                      statusMsg!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: isError ? Colors.redAccent : Colors.greenAccent.shade700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Закрыть'),
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _buildRestTimerBanner(BuildContext context) {
    final store = LocalStore.instance;
    final startMs = store.activeTimerStartMs;
    if (startMs == null) return const SizedBox.shrink();
    final diffSec = ((DateTime.now().millisecondsSinceEpoch - startMs) / 1000).floor();
    if (diffSec < 0 || diffSec >= 300) return const SizedBox.shrink();

    final m = (diffSec ~/ 60).toString().padLeft(2, '0');
    final s = (diffSec % 60).toString().padLeft(2, '0');
    final isReady = diffSec >= 180;
    final cs = Theme.of(context).colorScheme;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isReady ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isReady ? cs.primary : cs.outlineVariant,
          width: isReady ? 1.5 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isReady ? cs.primary : cs.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              isReady ? Icons.notifications_active : Icons.timer,
              size: 20,
              color: isReady ? cs.onPrimary : cs.onSecondaryContainer,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        store.activeTimerExercise != null && store.activeTimerExercise!.isNotEmpty
                            ? 'Отдых: ${store.activeTimerExercise}'
                            : 'Таймер отдыха',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    Text(
                      '$m:$s / 03:00',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        fontFamily: 'monospace',
                        color: isReady ? cs.primary : cs.onSurface,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (diffSec / 180.0).clamp(0.0, 1.0),
                    minHeight: 4,
                    backgroundColor: cs.outlineVariant.withOpacity(0.3),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      isReady ? Colors.greenAccent.shade700 : cs.primary,
                    ),
                  ),
                ),
                if (isReady) ...[
                  const SizedBox(height: 2),
                  Text(
                    '🔔 3:00 прошло! Пора на подход (до 5:00)',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.close, size: 20),
            tooltip: 'Сбросить таймер',
            onPressed: () {
              store.clearRestTimer();
              store.save();
              _lastNotifStartMs = null;
              _lastNotifPhase = -1;
              NotificationService.cancelNotification();
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = LocalStore.instance;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _tabIndex == 0 ? 'Sumday' : 'Sumday • Питание',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Аналитика и рекорды',
            icon: const Icon(Icons.insights_rounded),
            onPressed: _openAnalyticsSheet,
          ),
          IconButton(
            tooltip: store.soundEnabled ? 'Звук таймера включён' : 'Звук таймера выключен',
            icon: Icon(
              store.soundEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              color: store.soundEnabled ? null : Theme.of(context).colorScheme.outline,
            ),
            onPressed: () {
              setState(() {
                store.soundEnabled = !store.soundEnabled;
                store.save();
                if (store.activeTimerStartMs != null) {
                  _lastNotifPhase = -1;
                }
              });
              ScaffoldMessenger.of(context).clearSnackBars();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    store.soundEnabled
                        ? '🔊 Звук таймера включён'
                        : '🔇 Звук таймера отключён',
                  ),
                  duration: const Duration(seconds: 1),
                ),
              );
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            tooltip: 'Настройки',
            onSelected: (val) {
              if (val == 'color') {
                _openColorPickerDialog();
              } else if (val == 'theme') {
                store.isDark = !store.isDark;
                store.save();
                widget.onUpdate();
                setState(() {});
              } else if (val == 'sound') {
                _openSoundSettingsDialog();
              } else if (val == 'backup') {
                _openBackupDialog();
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(
                value: 'color',
                child: Row(
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: Color(store.themeColorValue),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white24),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Text('Цвет оформления'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'theme',
                child: Row(
                  children: [
                    Icon(
                      store.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Text(store.isDark ? 'Светлая тема' : 'Тёмная тема'),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'sound',
                child: Row(
                  children: [
                    Icon(Icons.tune, size: 20),
                    const SizedBox(width: 12),
                    Text('Настройки звука'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'backup',
                child: Row(
                  children: [
                    Icon(Icons.folder_zip_outlined, size: 20),
                    const SizedBox(width: 12),
                    Text('Резервная копия (Файл)'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          _buildRestTimerBanner(context),
          Expanded(
            child: _tabIndex == 0
                ? const WorkoutsTab()
                : NutritionTab(onOpenCalc: _openGoalCalcSheet),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.fitness_center_outlined),
            selectedIcon: Icon(Icons.fitness_center),
            label: 'Тренировки',
          ),
          NavigationDestination(
            icon: Icon(Icons.restaurant_outlined),
            selectedIcon: Icon(Icons.restaurant),
            label: 'Питание',
          ),
        ],
      ),
    );
  }
}
// ==================== ВКЛАДКА 1: ТРЕНИРОВКИ ====================

class WorkoutsTab extends StatefulWidget {
  const WorkoutsTab({super.key});
  @override
  State<WorkoutsTab> createState() => _WorkoutsTabState();
}

class _WorkoutsTabState extends State<WorkoutsTab> {
  DateTime _focusedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selectedDate = DateTime.now();
  Timer? _ticker;

  static const List<String> _months = [
    'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь',
    'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'
  ];
  static const List<String> _weekDays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

  @override
  void initState() {
    super.initState();
    // Таймер обновляет секунды с момента последнего подхода каждую секунду
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String _formatElapsedSince(int updatedAtMillis) {
    final clock = LocalStore.formatClockTime(updatedAtMillis);
    final diffSec =
        ((DateTime.now().millisecondsSinceEpoch - updatedAtMillis) / 1000).floor();
    if (diffSec < 0) return 'в $clock';
    if (diffSec < 180) {
      final m = (diffSec ~/ 60).toString().padLeft(2, '0');
      final s = (diffSec % 60).toString().padLeft(2, '0');
      return '⏱ $m:$s (в $clock)';
    }
    if (diffSec < 300) {
      final m = (diffSec ~/ 60).toString().padLeft(2, '0');
      final s = (diffSec % 60).toString().padLeft(2, '0');
      return '🔔 $m:$s • Пора! (в $clock)';
    }
    // После 5:00 таймер останавливается и не считает дальше
    return 'в $clock';
  }

  Future<void> _confirmDeleteWorkout(WorkoutItem w) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить упражнение?'),
        content: Text('Удалить «${w.exercise}» и все его подходы (${w.setsSummary})?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() => LocalStore.instance.workouts.removeWhere((x) => x.id == w.id));
      LocalStore.instance.save();
    }
  }

  Future<void> _openDayLabelDialog(String dateStr) async {
    final store = LocalStore.instance;
    final ctrl = TextEditingController(text: store.dayLabels[dateStr] ?? '');
    const presets = [
      'Верх',
      'Низ',
      'Грудь + Трицепс',
      'Спина + Бицепс',
      'Ноги + Плечи',
      'Фулбоди',
      'Руки / Плечи',
      'Кардио / Пресс',
    ];

    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Подписать день ($dateStr)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: presets.map((p) {
                  return ActionChip(
                    label: Text(p, style: const TextStyle(fontSize: 12)),
                    onPressed: () => ctrl.text = p,
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Название тренировочного дня',
                  hintText: 'Например: Верх / Низ / Спина',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (store.dayLabels.containsKey(dateStr))
            TextButton(
              onPressed: () => Navigator.pop(ctx, '__CLEAR__'),
              child: const Text('Очистить', style: TextStyle(color: Colors.redAccent)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (saved != null && mounted) {
      setState(() {
        if (saved == '__CLEAR__' || saved.isEmpty) {
          store.dayLabels.remove(dateStr);
        } else {
          store.dayLabels[dateStr] = saved;
        }
      });
      store.save();
    }
  }

  Future<void> _openWorkoutSheet({WorkoutItem? existing}) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AddWorkoutSheet(
        targetDate: LocalStore.formatDate(_selectedDate),
        existing: existing,
      ),
    );
    if (changed == true && mounted) setState(() {});
  }

  void _shiftPeriod(int dir) {
    setState(() {
      if (LocalStore.instance.calCollapsed) {
        _selectedDate = _selectedDate.add(Duration(days: 7 * dir));
        _focusedMonth = DateTime(_selectedDate.year, _selectedDate.month);
      } else {
        _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + dir);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final store = LocalStore.instance;
    final selectedStr = LocalStore.formatDate(_selectedDate);
    final dayLabel = store.dayLabels[selectedStr];
    final dayWorkouts = store.workouts.where((w) => w.date == selectedStr).toList();
    final totalTonnage = dayWorkouts.fold(0.0, (s, x) => s + x.tonnage);

    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _shiftPeriod(-1),
                ),
                Text(
                  '${_months[_focusedMonth.month - 1]} ${_focusedMonth.year}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: store.calCollapsed ? 'Развернуть месяц' : 'Свернуть до недели',
                      icon: Icon(store.calCollapsed ? Icons.unfold_more : Icons.unfold_less),
                      onPressed: () {
                        setState(() => store.calCollapsed = !store.calCollapsed);
                        store.save();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => _shiftPeriod(1),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: _weekDays
                  .map((d) => Expanded(
                        child: Center(
                          child: Text(d, style: TextStyle(fontSize: 12, color: cs.outline)),
                        ),
                      ))
                  .toList(),
            ),
          ),
          const SizedBox(height: 6),
          store.calCollapsed ? _buildWeekStrip(cs) : _buildMonthGrid(cs),
          InkWell(
            onTap: () {
              setState(() => store.calCollapsed = !store.calCollapsed);
              store.save();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  Container(
                    width: 36,
                    height: 3,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Container(
                    width: 24,
                    height: 3,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      selectedStr,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _openDayLabelDialog(selectedStr),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: dayLabel != null ? cs.primaryContainer : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.label_outline,
                              size: 14,
                              color: dayLabel != null ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              dayLabel ?? '+ цель',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: dayLabel != null ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (totalTonnage > 0)
                      Text(
                        '${totalTonnage.toStringAsFixed(0)} кг',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: cs.primary),
                      ),
                  ],
                ),
                if (dayWorkouts.length >= 2) ...[
                  Builder(
                    builder: (ctx) {
                      final times = dayWorkouts.map((w) => w.updatedAt).toList()..sort();
                      final minTime = times.first;
                      final maxTime = times.last;
                      final diffMin = ((maxTime - minTime) / 60000).round();
                      if (diffMin < 2) return const SizedBox.shrink();
                      final durStr = diffMin >= 60 ? '${diffMin ~/ 60} ч ${diffMin % 60} мин' : '$diffMin мин';
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '⏱ Длительность: ~$durStr (${LocalStore.formatClockTime(minTime)} — ${LocalStore.formatClockTime(maxTime)})',
                          style: TextStyle(fontSize: 11, color: cs.outline, fontWeight: FontWeight.w500),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: dayWorkouts.isEmpty
                ? Center(
                    child: Text(
                      'За этот день записей нет.\nНажми «+ Упражнение», чтобы добавить подходы.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.outline),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                    itemCount: dayWorkouts.length,
                    itemBuilder: (ctx, i) {
                      final w = dayWorkouts[i];
                      final setsFormatted = w.setsSummary;

                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          onTap: () => _openWorkoutSheet(existing: w),
                          onLongPress: () => _confirmDeleteWorkout(w),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  w.exercise,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHighest.withOpacity(0.5),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.access_time, size: 11, color: cs.outline),
                                    const SizedBox(width: 4),
                                    Text(
                                      LocalStore.formatClockTime(w.updatedAt),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: cs.outline,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '$setsFormatted${w.notes.isNotEmpty ? '\n${w.notes}' : ''}',
                              style: const TextStyle(height: 1.35),
                            ),
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '${w.tonnage > 0 ? (w.tonnage % 1 == 0 ? w.tonnage.toInt() : w.tonnage.toStringAsFixed(1)) : 0} кг',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: cs.primary,
                                ),
                              ),
                              const Text(
                                'тоннаж',
                                style: TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openWorkoutSheet(),
        icon: const Icon(Icons.add),
        label: const Text('Упражнение'),
      ),
    );
  }

  Widget _buildWeekStrip(ColorScheme cs) {
    final monday = _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
    final todayStr = LocalStore.formatDate(DateTime.now());
    final selectedStr = LocalStore.formatDate(_selectedDate);
    final marked = LocalStore.instance.workouts.map((w) => w.date).toSet();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: List.generate(7, (i) {
          final d = monday.add(Duration(days: i));
          final dStr = LocalStore.formatDate(d);
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: _dayCell(
                cs,
                d,
                dStr == selectedStr,
                dStr == todayStr,
                marked.contains(dStr),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildMonthGrid(ColorScheme cs) {
    final first = DateTime(_focusedMonth.year, _focusedMonth.month, 1);
    final days = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0).day;
    final lead = first.weekday - 1;
    final todayStr = LocalStore.formatDate(DateTime.now());
    final selectedStr = LocalStore.formatDate(_selectedDate);
    final marked = LocalStore.instance.workouts.map((w) => w.date).toSet();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: lead + days,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 7,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          childAspectRatio: 1.2,
        ),
        itemBuilder: (ctx, idx) {
          if (idx < lead) return const SizedBox.shrink();
          final d = DateTime(_focusedMonth.year, _focusedMonth.month, idx - lead + 1);
          final dStr = LocalStore.formatDate(d);
          return _dayCell(
            cs,
            d,
            dStr == selectedStr,
            dStr == todayStr,
            marked.contains(dStr),
          );
        },
      ),
    );
  }

  Widget _dayCell(ColorScheme cs, DateTime d, bool isSel, bool isToday, bool hasW) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() {
        _selectedDate = d;
        _focusedMonth = DateTime(d.year, d.month);
      }),
      child: Container(
        height: 44,
        decoration: BoxDecoration(
          color: isSel ? cs.primaryContainer : null,
          borderRadius: BorderRadius.circular(10),
          border: isToday && !isSel ? Border.all(color: cs.primary, width: 1.4) : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${d.day}',
              style: TextStyle(
                fontWeight: isSel || isToday ? FontWeight.bold : FontWeight.normal,
                color: isSel ? cs.onPrimaryContainer : cs.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hasW ? (isSel ? cs.onPrimaryContainer : cs.primary) : Colors.transparent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetRowCtrls {
  final TextEditingController weightCtrl;
  final TextEditingController repsCtrl;
  _SetRowCtrls({String weight = '100', String reps = '10'})
      : weightCtrl = TextEditingController(text: weight),
        repsCtrl = TextEditingController(text: reps);
}

class AddWorkoutSheet extends StatefulWidget {
  final String targetDate;
  final WorkoutItem? existing;
  const AddWorkoutSheet({super.key, required this.targetDate, this.existing});

  @override
  State<AddWorkoutSheet> createState() => _AddWorkoutSheetState();
}

class _AddWorkoutSheetState extends State<AddWorkoutSheet> {
  late final TextEditingController _exCtrl;
  late final TextEditingController _notesCtrl;
  final List<_SetRowCtrls> _rows = [];
  WorkoutItem? _lastWorkout;
  bool _showAllQuick = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _exCtrl = TextEditingController(text: e?.exercise ?? '');
    _notesCtrl = TextEditingController(text: e?.notes ?? '');

    if (e != null) {
      _lastWorkout = LocalStore.instance.getLastWorkoutForExercise(e.exercise, excludeId: e.id);
      if (e.setsList.isNotEmpty) {
        for (final s in e.setsList) {
          _rows.add(_SetRowCtrls(weight: s.weightStr, reps: '${s.reps}'));
        }
      }
    } else {
      _rows.add(_SetRowCtrls(weight: '', reps: ''));
    }

    _exCtrl.addListener(_onExerciseNameChanged);
  }

  void _onExerciseNameChanged() {
    final q = _exCtrl.text.trim();
    final prev = LocalStore.instance.getLastWorkoutForExercise(q, excludeId: widget.existing?.id);
    if (prev != _lastWorkout) {
      setState(() {
        _lastWorkout = prev;
        if (widget.existing == null && prev != null && prev.setsList.isNotEmpty) {
          if (_rows.isEmpty || (_rows.length == 1 && _rows[0].weightCtrl.text.isEmpty)) {
            _rows.clear();
            _rows.add(_SetRowCtrls(weight: prev.setsList[0].weightStr, reps: ''));
          }
        }
      });
    }
  }

  void _selectExercise(String ex) {
    _exCtrl.text = ex;
    final prev = LocalStore.instance.getLastWorkoutForExercise(ex, excludeId: widget.existing?.id);
    setState(() {
      _lastWorkout = prev;
      if (widget.existing == null && prev != null && prev.setsList.isNotEmpty) {
        if (_rows.isEmpty || (_rows.length == 1 && _rows[0].weightCtrl.text.isEmpty)) {
          _rows.clear();
          _rows.add(_SetRowCtrls(weight: prev.setsList[0].weightStr, reps: ''));
        }
      }
    });
  }

  void _addRow() {
    setState(() {
      final nextIndex = _rows.length;
      String nextWeight = '';
      String nextReps = '';
      if (_lastWorkout != null && _lastWorkout!.setsList.length > nextIndex) {
        nextWeight = _lastWorkout!.setsList[nextIndex].weightStr;
        nextReps = _lastWorkout!.setsList[nextIndex].repsStr;
      } else if (_rows.isNotEmpty) {
        nextWeight = _rows.last.weightCtrl.text;
        nextReps = _rows.last.repsCtrl.text;
      }
      _rows.add(_SetRowCtrls(weight: nextWeight, reps: nextReps));
    });
  }

  void _repeatAllFromPrevious() {
    if (_lastWorkout == null) return;
    setState(() {
      _rows.clear();
      for (final s in _lastWorkout!.setsList) {
        _rows.add(_SetRowCtrls(weight: s.weightStr, reps: '${s.reps}'));
      }
    });
  }

  Future<void> _confirmDeleteThisWorkout() async {
    final e = widget.existing;
    if (e == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить упражнение?'),
        content: Text('Удалить «${e.exercise}» и все подходы (${e.setsSummary})?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      LocalStore.instance.workouts.removeWhere((x) => x.id == e.id);
      LocalStore.instance.save();
      Navigator.pop(context, true);
    }
  }

  Future<void> _addQuickExerciseDialog() async {
    final ctrl = TextEditingController(text: _exCtrl.text.trim());
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Новое упражнение в быстрый доступ'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Название упражнения'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Добавить'),
          ),
        ],
      ),
    );
    if (res != null && res.isNotEmpty && mounted) {
      final list = LocalStore.instance.quickExercises;
      if (!list.any((x) => x.toLowerCase() == res.toLowerCase())) {
        setState(() {
          list.insert(0, res);
          _exCtrl.text = res;
        });
        LocalStore.instance.save();
      } else {
        setState(() => _exCtrl.text = res);
      }
    }
  }

  Future<void> _confirmDeleteChip(String ex) async {
    final del = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить упражнение?'),
        content: Text('Убрать «$ex» из меню быстрого доступа?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Удалить')),
        ],
      ),
    );
    if (del == true && mounted) {
      setState(() => LocalStore.instance.quickExercises.remove(ex));
      LocalStore.instance.save();
    }
  }

  void _saveWorkout() {
    final name = _exCtrl.text.trim();
    if (name.isEmpty) return;

    final list = LocalStore.instance.quickExercises;
    if (!list.any((x) => x.toLowerCase() == name.toLowerCase())) {
      list.insert(0, name);
    }

    final sets = _rows.map((r) {
      final w = double.tryParse(r.weightCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;
      final reps = double.tryParse(r.repsCtrl.text.trim().replaceAll(',', '.')) ?? 1.0;
      return WorkoutSet(weight: w, reps: reps);
    }).toList();

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final store = LocalStore.instance;
    if (widget.existing != null) {
      final idx = store.workouts.indexWhere((x) => x.id == widget.existing!.id);
      if (idx != -1) {
        store.workouts[idx] = WorkoutItem(
          id: widget.existing!.id,
          date: widget.targetDate,
          exercise: name,
          setsList: sets,
          notes: _notesCtrl.text.trim(),
          updatedAt: nowMs,
        );
      }
    } else {
      store.workouts.add(WorkoutItem(
        id: nowMs,
        date: widget.targetDate,
        exercise: name,
        setsList: sets,
        notes: _notesCtrl.text.trim(),
        updatedAt: nowMs,
      ));
    }
    // Запуск таймера отдыха после записи / обновления подхода
    store.startRestTimer(name);
    store.save();
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final quick = LocalStore.instance.quickExercises;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  widget.existing == null ? 'Новое упражнение' : 'Изменить подходы',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                // Маленький зеленый плюсик в правом верхнем углу для добавления в быстрый доступ
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _addQuickExerciseDialog,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: const Color(0xFF00C853).withOpacity(0.18),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF00E676), width: 1.5),
                    ),
                    child: const Icon(Icons.add, size: 18, color: Color(0xFF00E676)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _exCtrl,
              decoration: InputDecoration(
                labelText: 'Название упражнения',
                hintText: 'Начните вводить или выберите ниже...',
                prefixIcon: const Icon(Icons.fitness_center),
                suffixIcon: _exCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _exCtrl.clear();
                          setState(() {});
                        },
                      )
                    : null,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Builder(
              builder: (ctx) {
                final q = _exCtrl.text.trim().toLowerCase();
                final List<String> filtered = q.isEmpty
                    ? (_showAllQuick ? quick : quick.take(6).toList())
                    : quick.where((x) => x.toLowerCase().contains(q)).toList();

                if (filtered.isEmpty && q.isEmpty) return const SizedBox.shrink();

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ...filtered.map((ex) => GestureDetector(
                              onLongPress: () => _confirmDeleteChip(ex),
                              child: ActionChip(
                                label: Text(ex, style: const TextStyle(fontSize: 12)),
                                onPressed: () => _selectExercise(ex),
                              ),
                            )),
                        if (q.isEmpty && quick.length > 6)
                          ActionChip(
                            avatar: Icon(
                              _showAllQuick ? Icons.expand_less : Icons.expand_more,
                              size: 16,
                            ),
                            label: Text(
                              _showAllQuick ? 'Свернуть' : 'Все (${quick.length})',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                            onPressed: () => setState(() => _showAllQuick = !_showAllQuick),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
            if (_lastWorkout != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary.withOpacity(0.25),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.history, size: 18, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'В прошлый раз (${_lastWorkout!.date}): ${_lastWorkout!.setsSummary}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: _repeatAllFromPrevious,
                      child: const Text('Повторить всё', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Подходы (Вес кг / Повторения):',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 6),
            ..._rows.asMap().entries.map((entry) {
              final i = entry.key;
              final r = entry.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        '#${i + 1}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: TextField(
                        controller: r.weightCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Вес (кг)',
                          border: OutlineInputBorder(),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Text('/', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    Expanded(
                      flex: 5,
                      child: Row(
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              final cur = double.tryParse(r.repsCtrl.text.replaceAll(',', '.')) ?? 1.0;
                              if (cur > 1.0) {
                                final nxt = cur - 1.0;
                                r.repsCtrl.text = nxt % 1 == 0 ? nxt.toInt().toString() : nxt.toString();
                                setState(() {});
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.6),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.remove, size: 16),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: TextField(
                              controller: r.repsCtrl,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              decoration: const InputDecoration(
                                labelText: 'Повт.',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              final cur = double.tryParse(r.repsCtrl.text.replaceAll(',', '.')) ?? 0.0;
                              final nxt = cur + 1.0;
                              r.repsCtrl.text = nxt % 1 == 0 ? nxt.toInt().toString() : nxt.toString();
                              setState(() {});
                            },
                            child: Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.6),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.add, size: 16),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, size: 20),
                      onPressed:
                          _rows.length > 1 ? () => setState(() => _rows.removeAt(i)) : null,
                    ),
                  ],
                ),
              );
            }),
            OutlinedButton.icon(
              onPressed: _addRow,
              icon: const Icon(Icons.add),
              label: const Text('Ещё подход'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _notesCtrl,
              decoration: const InputDecoration(
                labelText: 'Заметка (необязательно)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _saveWorkout,
              icon: const Icon(Icons.check),
              label: const Text('Сохранить'),
            ),
            if (widget.existing != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.redAccent,
                  side: const BorderSide(color: Colors.redAccent),
                ),
                onPressed: _confirmDeleteThisWorkout,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Удалить упражнение'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ==================== ВКЛАДКА 2: ПИТАНИЕ И КБЖУ ====================

class NutritionTab extends StatefulWidget {
  final VoidCallback onOpenCalc;
  const NutritionTab({super.key, required this.onOpenCalc});
  @override
  State<NutritionTab> createState() => _NutritionTabState();
}

class _NutritionTabState extends State<NutritionTab> {
  DateTime _selectedDate = DateTime.now();

  Future<void> _openFoodSearch() async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FoodSearchModal(targetDate: LocalStore.formatDate(_selectedDate)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _editLoggedFoodDialog(FoodLogEntry entry) async {
    final s = LocalStore.instance;
    final currentGrams = entry.grams > 0 ? entry.grams : 100.0;
    final calPer100 = entry.calories / (currentGrams / 100.0);
    final pPer100 = entry.protein / (currentGrams / 100.0);
    final fPer100 = entry.fat / (currentGrams / 100.0);
    final cPer100 = entry.carbs / (currentGrams / 100.0);

    final nameCtrl = TextEditingController(text: entry.foodName);
    final gramsCtrl = TextEditingController(text: entry.grams.toStringAsFixed(0));

    final updated = await showDialog<FoodLogEntry>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Изменить запись в дневнике'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Продукт'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: gramsCtrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Вес порции (г)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            onPressed: () {
              final newGrams =
                  double.tryParse(gramsCtrl.text.replaceAll(',', '.')) ?? entry.grams;
              final ratio = newGrams / 100.0;
              Navigator.pop(
                ctx,
                FoodLogEntry(
                  id: entry.id,
                  date: entry.date,
                  foodName: nameCtrl.text.trim().isEmpty
                      ? entry.foodName
                      : nameCtrl.text.trim(),
                  grams: newGrams,
                  calories: calPer100 * ratio,
                  protein: pPer100 * ratio,
                  fat: fPer100 * ratio,
                  carbs: cPer100 * ratio,
                ),
              );
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (updated != null && mounted) {
      final idx = s.foodLogs.indexWhere((e) => e.id == entry.id);
      if (idx != -1) {
        setState(() => s.foodLogs[idx] = updated);
        s.save();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = LocalStore.instance;
    final cs = Theme.of(context).colorScheme;
    final dateStr = LocalStore.formatDate(_selectedDate);
    final todayStr = LocalStore.formatDate(DateTime.now());
    final logs = s.foodLogs.where((f) => f.date == dateStr).toList().reversed.toList();

    double sumCal = 0, sumP = 0, sumF = 0, sumC = 0;
    for (final item in logs) {
      sumCal += item.calories;
      sumP += item.protein;
      sumF += item.fat;
      sumC += item.carbs;
    }
    final diffCal = s.targetCal - sumCal;

    return Scaffold(
      body: Column(
        children: [
          Card(
            margin: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: widget.onOpenCalc,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.track_changes, size: 18, color: cs.onPrimaryContainer),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${s.goalTitle} • ${s.activityTitle} (${s.userWeight.toInt()}кг/${s.userHeight.toInt()}см)',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: cs.onPrimaryContainer,
                              ),
                            ),
                          ),
                          Icon(Icons.tune, size: 16, color: cs.onPrimaryContainer),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left),
                        onPressed: () => setState(() =>
                            _selectedDate = _selectedDate.subtract(const Duration(days: 1))),
                      ),
                      Text(
                        dateStr == todayStr ? 'Сегодня ($dateStr)' : dateStr,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.chevron_right),
                        onPressed: () => setState(
                            () => _selectedDate = _selectedDate.add(const Duration(days: 1))),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        diffCal >= 0
                            ? 'Осталось: ${diffCal.toStringAsFixed(0)} ккал'
                            : 'Превышение: ${(-diffCal).toStringAsFixed(0)} ккал',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: diffCal >= 0 ? cs.primary : Colors.redAccent,
                        ),
                      ),
                      Text(
                        '${sumCal.toStringAsFixed(0)} / ${s.targetCal.toStringAsFixed(0)} ккал',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: s.targetCal > 0 ? (sumCal / s.targetCal).clamp(0.0, 1.0) : 0.0,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _MacroBar(
                          label: 'Белки',
                          cur: sumP,
                          max: s.targetP,
                          color: Colors.blue,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _MacroBar(
                          label: 'Жиры',
                          cur: sumF,
                          max: s.targetF,
                          color: Colors.orange,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _MacroBar(
                          label: 'Углеводы',
                          cur: sumC,
                          max: s.targetC,
                          color: Colors.green,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: logs.isEmpty
                ? Center(
                    child: Text(
                      'Записей о питании за этот день нет.\nНажми «+ Добавить продукт», чтобы выбрать еду.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.outline, fontSize: 13),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 88),
                    itemCount: logs.length,
                    itemBuilder: (ctx, i) {
                      final item = logs[i];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          onTap: () => _editLoggedFoodDialog(item),
                          title: Text(
                            item.foodName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${item.grams.toStringAsFixed(0)} г • ${item.calories.toStringAsFixed(0)} ккал\n'
                            'Б: ${item.protein.toStringAsFixed(1)} | Ж: ${item.fat.toStringAsFixed(1)} | У: ${item.carbs.toStringAsFixed(1)}',
                          ),
                          isThreeLine: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Изменить граммы',
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                onPressed: () => _editLoggedFoodDialog(item),
                              ),
                              IconButton(
                                tooltip: 'Удалить',
                                icon: const Icon(Icons.delete_outline, size: 20),
                                onPressed: () {
                                  setState(() => s.foodLogs.removeWhere((e) => e.id == item.id));
                                  s.save();
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openFoodSearch,
        icon: const Icon(Icons.add),
        label: const Text('Добавить продукт'),
      ),
    );
  }
}

class _MacroBar extends StatelessWidget {
  final String label;
  final double cur, max;
  final Color color;
  const _MacroBar({
    required this.label,
    required this.cur,
    required this.max,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        Text(
          '${cur.toStringAsFixed(0)} / ${max.toStringAsFixed(0)} г',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: max > 0 ? (cur / max).clamp(0.0, 1.0) : 0.0,
          color: color,
          minHeight: 6,
        ),
      ],
    );
  }
}

class GoalCalculatorSheet extends StatefulWidget {
  const GoalCalculatorSheet({super.key});
  @override
  State<GoalCalculatorSheet> createState() => _GoalCalculatorSheetState();
}

class _GoalCalculatorSheetState extends State<GoalCalculatorSheet> {
  final s = LocalStore.instance;
  late final TextEditingController _wCtrl;
  late final TextEditingController _hCtrl;
  late final TextEditingController _aCtrl;
  late String _goal;
  late String _activity;
  late bool _isMale;

  @override
  void initState() {
    super.initState();
    _wCtrl = TextEditingController(text: s.userWeight.toStringAsFixed(0));
    _hCtrl = TextEditingController(text: s.userHeight.toStringAsFixed(0));
    _aCtrl = TextEditingController(text: '${s.userAge}');
    _goal = s.goal;
    _activity = s.activity;
    _isMale = s.isMale;
  }

  void _applyAndRecalc() {
    s.userWeight = double.tryParse(_wCtrl.text.replaceAll(',', '.')) ?? 75;
    s.userHeight = double.tryParse(_hCtrl.text.replaceAll(',', '.')) ?? 180;
    s.userAge = int.tryParse(_aCtrl.text) ?? 20;
    s.isMale = _isMale;
    s.goal = _goal;
    s.activity = _activity;
    s.recalculateMacros();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Настройка цели и расчёт КБЖУ',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _wCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Вес (кг)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => _applyAndRecalc(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _hCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Рост (см)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => _applyAndRecalc(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _aCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Возраст',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => _applyAndRecalc(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('Моя цель:', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Набор мышечной массы'),
                  selected: _goal == 'gain',
                  onSelected: (_) {
                    _goal = 'gain';
                    _applyAndRecalc();
                  },
                ),
                ChoiceChip(
                  label: const Text('Поддержание'),
                  selected: _goal == 'maintain',
                  onSelected: (_) {
                    _goal = 'maintain';
                    _applyAndRecalc();
                  },
                ),
                ChoiceChip(
                  label: const Text('Похудение'),
                  selected: _goal == 'loss',
                  onSelected: (_) {
                    _goal = 'loss';
                    _applyAndRecalc();
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text('Как часто занимаюсь:', style: TextStyle(fontWeight: FontWeight.w600)),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Занимаюсь через день (3–4 раза в неделю)'),
              value: _activity == 'every_other_day',
              onChanged: (_) {
                _activity = 'every_other_day';
                _applyAndRecalc();
              },
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('1–2 раза в неделю'),
              value: _activity == 'light',
              onChanged: (_) {
                _activity = 'light';
                _applyAndRecalc();
              },
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Каждый день / тяжёлые тренировки'),
              value: _activity == 'daily',
              onChanged: (_) {
                _activity = 'daily';
                _applyAndRecalc();
              },
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Без тренировок'),
              value: _activity == 'none',
              onChanged: (_) {
                _activity = 'none';
                _applyAndRecalc();
              },
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Твоя норма на день: ${s.targetCal.toInt()} ккал\n'
                  'Белки: ${s.targetP.toInt()} г • Жиры: ${s.targetF.toInt()} г • Углеводы: ${s.targetC.toInt()} г',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () {
                _applyAndRecalc();
                s.save();
                Navigator.pop(context);
              },
              icon: const Icon(Icons.check),
              label: const Text('Применить норму КБЖУ'),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================== ПОИСК, РЕДАКТИРОВАНИЕ И УДАЛЕНИЕ ПРОДУКТОВ В БАЗЕ ====================

class FoodSearchModal extends StatefulWidget {
  final String targetDate;
  const FoodSearchModal({super.key, required this.targetDate});
  @override
  State<FoodSearchModal> createState() => _FoodSearchModalState();
}

class _FoodSearchModalState extends State<FoodSearchModal> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _gramsCtrl = TextEditingController(text: '100');
  List<FoodCatalogItem> _items = [];
  FoodCatalogItem? _selected;
  double _grams = 100;
  bool _onlyFavorites = false;

  @override
  void initState() {
    super.initState();
    _refreshList();
  }

  void _refreshList() {
    setState(() {
      var list = LocalStore.instance.searchCatalog(_searchCtrl.text);
      if (_onlyFavorites) {
        list = list.where((x) => x.isFavorite).toList();
      }
      // Favorites go first, then alphabetical
      list.sort((a, b) {
        if (a.isFavorite != b.isFavorite) {
          return a.isFavorite ? -1 : 1;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      _items = list;
      if (_selected != null) {
        final found = LocalStore.instance.catalogFoods
            .where((x) => x.id == _selected!.id)
            .toList();
        _selected = found.isNotEmpty ? found.first : null;
      }
    });
  }

  Future<void> _openCreateOrEditCatalogFood({FoodCatalogItem? existing}) async {
    final nameCtrl = TextEditingController(
      text: existing?.name ?? _searchCtrl.text.trim(),
    );
    final calCtrl = TextEditingController(
      text: existing != null ? existing.cal.toStringAsFixed(0) : '',
    );
    final pCtrl = TextEditingController(
      text: existing != null ? existing.p.toString() : '',
    );
    final fCtrl = TextEditingController(
      text: existing != null ? existing.f.toString() : '',
    );
    final cCtrl = TextEditingController(
      text: existing != null ? existing.c.toString() : '',
    );

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Новый продукт (на 100 г)' : 'Изменить продукт'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Название продукта'),
              ),
              TextField(
                controller: calCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Ккал на 100 г'),
              ),
              TextField(
                controller: pCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Белки (г)'),
              ),
              TextField(
                controller: fCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Жиры (г)'),
              ),
              TextField(
                controller: cCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Углеводы (г)'),
              ),
            ],
          ),
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'DELETE'),
              child: const Text('Удалить из базы', style: TextStyle(color: Colors.redAccent)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'CANCEL'),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'SAVE'),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (!mounted || action == null || action == 'CANCEL') return;
    final store = LocalStore.instance;

    if (action == 'DELETE' && existing != null) {
      store.deletedSeedNames.add(existing.name.toLowerCase());
      store.catalogFoods.removeWhere((x) => x.id == existing.id);
      store.save();
      _refreshList();
      return;
    }

    if (action == 'SAVE') {
      final name = nameCtrl.text.trim();
      if (name.isEmpty) return;
      final item = FoodCatalogItem(
        id: existing?.id ?? DateTime.now().microsecondsSinceEpoch,
        name: name,
        cal: double.tryParse(calCtrl.text.replaceAll(',', '.')) ?? 0,
        p: double.tryParse(pCtrl.text.replaceAll(',', '.')) ?? 0,
        f: double.tryParse(fCtrl.text.replaceAll(',', '.')) ?? 0,
        c: double.tryParse(cCtrl.text.replaceAll(',', '.')) ?? 0,
      );
      if (existing != null) {
        final idx = store.catalogFoods.indexWhere((x) => x.id == existing.id);
        if (idx != -1) store.catalogFoods[idx] = item;
      } else {
        store.catalogFoods.insert(0, item);
      }
      store.save();
      setState(() {
        _items = store.searchCatalog(_searchCtrl.text);
        _selected = item;
      });
    }
  }

  Future<void> _confirmDeleteCatalogItem(FoodCatalogItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить продукт из базы?'),
        content: Text('Удалить «${item.name}» из справочника продуктов?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Удалить')),
        ],
      ),
    );
    if (ok == true && mounted) {
      final store = LocalStore.instance;
      store.deletedSeedNames.add(item.name.toLowerCase());
      store.catalogFoods.removeWhere((x) => x.id == item.id);
      store.save();
      _refreshList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final food = _selected;
    final ratio = _grams / 100.0;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      builder: (ctx, scrollCtrl) {
        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (q) => _refreshList(),
                      decoration: const InputDecoration(
                        hintText: 'Поиск (картофель, рис, курица...)',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Добавить новый продукт в базу',
                    onPressed: () => _openCreateOrEditCatalogFood(),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  FilterChip(
                    avatar: Icon(
                      _onlyFavorites ? Icons.star : Icons.star_border,
                      size: 16,
                      color: _onlyFavorites ? Colors.amber : null,
                    ),
                    label: const Text('Избранное'),
                    selected: _onlyFavorites,
                    onSelected: (val) {
                      _onlyFavorites = val;
                      _refreshList();
                    },
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Найдено: ${_items.length}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: ListView.builder(
                  controller: scrollCtrl,
                  itemCount: _items.length,
                  itemBuilder: (ctx, i) {
                    final item = _items[i];
                    final isSel = food?.id == item.id;
                    return Card(
                      color: isSel
                          ? Theme.of(context).colorScheme.primaryContainer
                          : null,
                      child: ListTile(
                        title: Text(item.name),
                        subtitle: Text(
                          '100 г: ${item.cal.toStringAsFixed(0)} ккал • Б:${item.p} • Ж:${item.f} • У:${item.c}',
                        ),
                        onTap: () => setState(() => _selected = item),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: item.isFavorite ? 'Убрать из избранного' : 'В избранное',
                              icon: Icon(
                                item.isFavorite ? Icons.star : Icons.star_border,
                                color: item.isFavorite ? Colors.amber : Colors.grey,
                                size: 21,
                              ),
                              onPressed: () {
                                LocalStore.instance.toggleFoodFavorite(item.id);
                                _refreshList();
                              },
                            ),
                            IconButton(
                              tooltip: 'Изменить продукт',
                              icon: const Icon(Icons.edit_outlined, size: 19),
                              onPressed: () =>
                                  _openCreateOrEditCatalogFood(existing: item),
                            ),
                            IconButton(
                              tooltip: 'Удалить из базы',
                              icon: const Icon(Icons.delete_outline, size: 19),
                              onPressed: () => _confirmDeleteCatalogItem(item),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (food != null) ...[
                const Divider(),
                Text(food.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [50, 100, 150, 200, 250, 300].map((g) {
                    return ActionChip(
                      label: Text('$g г'),
                      onPressed: () {
                        _gramsCtrl.text = '$g';
                        setState(() => _grams = g.toDouble());
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SizedBox(
                      width: 110,
                      child: TextField(
                        controller: _gramsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Вес (г)',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(
                            () => _grams = double.tryParse(v.replaceAll(',', '.')) ?? 0),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Итого: ${(food.cal * ratio).toStringAsFixed(0)} ккал\n'
                        'Б: ${(food.p * ratio).toStringAsFixed(1)} | Ж: ${(food.f * ratio).toStringAsFixed(1)} | У: ${(food.c * ratio).toStringAsFixed(1)}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: () {
                    if (_grams <= 0) return;
                    LocalStore.instance.foodLogs.add(FoodLogEntry(
                      id: DateTime.now().millisecondsSinceEpoch,
                      date: widget.targetDate,
                      foodName: food.name,
                      grams: _grams,
                      calories: food.cal * ratio,
                      protein: food.p * ratio,
                      fat: food.f * ratio,
                      carbs: food.c * ratio,
                    ));
                    LocalStore.instance.save();
                    Navigator.pop(context, true);
                  },
                  icon: const Icon(Icons.check),
                  label: const Text('Добавить в дневник'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
// === КОНЕЦ ФАЙЛА MAIN.DART ===


// ==================== АНАЛИТИКА И ЛИЧНЫЕ РЕКОРДЫ ====================

class AnalyticsSheet extends StatefulWidget {
  final ValueChanged<String?>? onOpenCharts;
  const AnalyticsSheet({super.key, this.onOpenCharts});
  @override
  State<AnalyticsSheet> createState() => _AnalyticsSheetState();
}

class _AnalyticsSheetState extends State<AnalyticsSheet> {
  String? _selectedExercise;
  bool _showAllRecords = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final store = LocalStore.instance;
    final allWorkouts = store.workouts;

    final uniqueDays = allWorkouts.map((w) => w.date).toSet().length;
    final totalTonnage = allWorkouts.fold(0.0, (s, w) => s + w.tonnage);
    final totalSets = allWorkouts.fold(0, (s, w) => s + w.setsList.length);

    final exerciseMap = <String, List<WorkoutItem>>{};
    for (final w in allWorkouts) {
      final name = w.exercise.trim();
      if (name.isEmpty) continue;
      exerciseMap.putIfAbsent(name, () => []).add(w);
    }

    final exercises = exerciseMap.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (_selectedExercise == null && exercises.isNotEmpty) {
      _selectedExercise = exercises.first;
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.96,
      minChildSize: 0.5,
      builder: (ctx, scrollCtrl) => SingleChildScrollView(
        controller: scrollCtrl,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.emoji_events, color: Colors.amber, size: 28),
                const SizedBox(width: 10),
                const Text(
                  'Аналитика и Рекорды',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Top Summary 3 cards
            Row(
              children: [
                Expanded(
                  child: _buildMetricTile(
                    cs: cs,
                    icon: Icons.fitness_center,
                    title: 'Тоннаж',
                    value: totalTonnage >= 1000
                        ? '${(totalTonnage / 1000).toStringAsFixed(1)} т'
                        : '${totalTonnage.toInt()} кг',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildMetricTile(
                    cs: cs,
                    icon: Icons.calendar_today,
                    title: 'Тренировок',
                    value: '$uniqueDays дн.',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildMetricTile(
                    cs: cs,
                    icon: Icons.repeat,
                    title: 'Подходов',
                    value: '$totalSets',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Big button to open Charts
            FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                widget.onOpenCharts?.call(_selectedExercise);
              },
              icon: const Icon(Icons.show_chart_rounded),
              label: const Text(
                '📈 Графики прогресса (кг, повторы, тоннаж)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () {
                double? initW;
                double? initR;
                String? initEx = _selectedExercise;
                if (initEx != null && exerciseMap.containsKey(initEx)) {
                  double maxRm = 0;
                  for (final w in exerciseMap[initEx]!) {
                    final bs = w.bestOneRmSet;
                    if (bs != null) {
                      final rm = WorkoutItem.calcOneRmEpley(bs.weight, bs.reps);
                      if (rm > maxRm) {
                        maxRm = rm;
                        initW = bs.weight;
                        initR = bs.reps;
                      }
                    }
                  }
                }
                final navContext = Navigator.of(ctx).context;
                Navigator.pop(ctx);
                OneRmCalculatorSheet.open(
                  navContext,
                  initialWeight: initW,
                  initialReps: initR,
                  exerciseName: initEx,
                );
              },
              icon: const Icon(Icons.calculate_outlined),
              label: const Text(
                'Калькулятор 1RM и разминочных весов',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
            const SizedBox(height: 18),

            // Exercise Deep Dive Card (Overflow protected)
            if (exercises.isNotEmpty) ...[
              Card(
                elevation: 1,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Text(
                            'Упражнение:',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                isExpanded: true,
                                value: _selectedExercise,
                                items: exercises.map((e) {
                                  return DropdownMenuItem(
                                    value: e,
                                    child: Text(
                                      e,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) setState(() => _selectedExercise = val);
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 16),
                      if (_selectedExercise != null)
                        _buildExerciseDetails(cs, exerciseMap[_selectedExercise!] ?? []),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
            ],

            // All Exercise Records (🏆 PR List - collapsed by default)
            if (exercises.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'Пока нет данных о тренировках.\nДобавьте подходы во вкладке «Тренировки»!',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.outline),
                  ),
                ),
              )
            else ...[
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _showAllRecords = !_showAllRecords),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withOpacity(0.55),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cs.outlineVariant.withOpacity(0.45)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.emoji_events_outlined, color: Colors.amber, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Рекорды по всем упражнениям (${exercises.length})',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ),
                      Text(
                        _showAllRecords ? 'Свернуть' : 'Показать все',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _showAllRecords ? Icons.expand_less : Icons.expand_more,
                        color: cs.primary,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showAllRecords) ...[
                const SizedBox(height: 10),
                ...exercises.map((name) {
                  final list = exerciseMap[name] ?? [];
                  return _buildExerciseRecordCard(cs, name, list);
                }),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMetricTile({
    required ColorScheme cs,
    required IconData icon,
    required String title,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: cs.surfaceVariant.withOpacity(0.5),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant.withOpacity(0.4)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 22, color: cs.primary),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 2),
          Text(
            title,
            style: const TextStyle(fontSize: 11, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildExerciseDetails(ColorScheme cs, List<WorkoutItem> items) {
    if (items.isEmpty) return const SizedBox.shrink();

    double maxW = 0.0;
    String maxWRepsStr = '0';
    String maxWDate = '';
    double maxTonnage = 0.0;
    String maxTonnageDate = '';

    for (final it in items) {
      if (it.tonnage > maxTonnage) {
        maxTonnage = it.tonnage;
        maxTonnageDate = it.date;
      }
      for (final s in it.setsList) {
        if (s.weight > maxW) {
          maxW = s.weight;
          maxWRepsStr = s.repsStr;
          maxWDate = it.date;
        }
      }
    }

    final maxWStr = maxW % 1 == 0 ? maxW.toInt().toString() : maxW.toString();
    final maxTStr = maxTonnage % 1 == 0 ? maxTonnage.toInt().toString() : maxTonnage.toStringAsFixed(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.withOpacity(0.5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.emoji_events, size: 16, color: Colors.amber),
                        SizedBox(width: 4),
                        Text('Рекорд веса', style: TextStyle(fontSize: 11, color: Colors.amber, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$maxWStr кг × $maxWRepsStr',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    Text(maxWDate, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: cs.primary.withOpacity(0.4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.stacked_bar_chart, size: 16, color: cs.primary),
                        const SizedBox(width: 4),
                        Text('Рекорд тоннажа', style: TextStyle(fontSize: 11, color: cs.primary, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$maxTStr кг',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    Text(maxTonnageDate, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                  ],
                ),
              ),
            ),
          ],
        ),

      ],
    );
  }

  Widget _buildExerciseRecordCard(ColorScheme cs, String name, List<WorkoutItem> items) {
    double maxW = 0.0;
    String maxWRepsStr = '';
    String maxWDate = '';
    double bestTonnage = 0.0;
    int totalSets = 0;

    for (final it in items) {
      totalSets += it.setsList.length;
      if (it.tonnage > bestTonnage) bestTonnage = it.tonnage;
      for (final s in it.setsList) {
        if (s.weight > maxW) {
          maxW = s.weight;
          maxWRepsStr = s.repsStr;
          maxWDate = it.date;
        }
      }
    }

    final maxWStr = maxW % 1 == 0 ? maxW.toInt().toString() : maxW.toString();
    final bestTStr = bestTonnage % 1 == 0 ? bestTonnage.toInt().toString() : bestTonnage.toStringAsFixed(0);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: ListTile(
        onTap: () {
          setState(() => _selectedExercise = name);
        },
        leading: const CircleAvatar(
          backgroundColor: Color(0x22FFD700),
          child: Icon(Icons.emoji_events, color: Colors.amber, size: 20),
        ),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text('Подходов: $totalSets • Макс. тоннаж: $bestTStr кг', style: const TextStyle(fontSize: 12)),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '$maxWStr кг',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.amber),
            ),
            if (maxWRepsStr.isNotEmpty)
              Text('× $maxWRepsStr ($maxWDate)', style: const TextStyle(fontSize: 10, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}

// ==================== ИНТЕРАКТИВНЫЕ ГРАФИКИ ПРОГРЕССА ====================

enum ChartMetric { weight, reps, tonnage }

class WorkoutChartsSheet extends StatefulWidget {
  final String? initialExercise;
  const WorkoutChartsSheet({super.key, this.initialExercise});
  @override
  State<WorkoutChartsSheet> createState() => _WorkoutChartsSheetState();
}

class _WorkoutChartsSheetState extends State<WorkoutChartsSheet> {
  late String _selectedExercise;
  ChartMetric _metric = ChartMetric.weight;
  int? _hoveredIndex;

  @override
  void initState() {
    super.initState();
    final store = LocalStore.instance;
    final allNames = store.workouts.map((w) => w.exercise.trim()).where((e) => e.isNotEmpty).toSet().toList();
    allNames.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (widget.initialExercise != null && allNames.contains(widget.initialExercise)) {
      _selectedExercise = widget.initialExercise!;
    } else if (allNames.isNotEmpty) {
      _selectedExercise = allNames.first;
    } else {
      _selectedExercise = '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final store = LocalStore.instance;

    final allNames = store.workouts.map((w) => w.exercise.trim()).where((e) => e.isNotEmpty).toSet().toList();
    allNames.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    // Collect data points for the selected exercise sorted by date ascending
    final items = store.workouts
        .where((w) => w.exercise.trim().toLowerCase() == _selectedExercise.trim().toLowerCase())
        .toList();
    items.sort((a, b) {
      final cmp = a.date.compareTo(b.date);
      if (cmp != 0) return cmp;
      return a.updatedAt.compareTo(b.updatedAt);
    });

    final dataPoints = <_ChartPoint>[];
    for (final it in items) {
      double val = 0.0;
      if (_metric == ChartMetric.weight) {
        val = it.setsList.fold(0.0, (m, s) => s.weight > m ? s.weight : m);
      } else if (_metric == ChartMetric.reps) {
        val = it.setsList.fold(0.0, (m, s) => s.reps > m ? s.reps : m);
      } else {
        val = it.tonnage;
      }
      dataPoints.add(_ChartPoint(
        date: it.date,
        value: val,
        rawItem: it,
      ));
    }

    // Determine min, max, delta
    double minVal = 0.0;
    double maxVal = 0.0;
    double deltaVal = 0.0;
    if (dataPoints.isNotEmpty) {
      minVal = dataPoints.first.value;
      maxVal = dataPoints.fold(0.0, (m, p) => p.value > m ? p.value : m);
      final lastVal = dataPoints.last.value;
      deltaVal = lastVal - minVal;
    }

    String metricName = 'Вес';
    String unit = 'кг';
    if (_metric == ChartMetric.reps) {
      metricName = 'Макс. повторы';
      unit = 'повт.';
    } else if (_metric == ChartMetric.tonnage) {
      metricName = 'Тоннаж';
      unit = 'кг';
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.92,
      maxChildSize: 0.96,
      minChildSize: 0.5,
      builder: (ctx, scrollCtrl) => SingleChildScrollView(
        controller: scrollCtrl,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.show_chart_rounded, color: Colors.greenAccent, size: 28),
                const SizedBox(width: 10),
                const Text(
                  'Графики прогресса',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Exercise Selector (safe dropdown)
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  children: [
                    const Icon(Icons.fitness_center, size: 18, color: Colors.grey),
                    const SizedBox(width: 8),
                    const Text('Упражнение:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          value: allNames.contains(_selectedExercise) ? _selectedExercise : (allNames.isNotEmpty ? allNames.first : null),
                          items: allNames.map((e) {
                            return DropdownMenuItem(
                              value: e,
                              child: Text(e, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) setState(() {
                              _selectedExercise = val;
                              _hoveredIndex = null;
                            });
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Metric Selector Tabs
            SegmentedButton<ChartMetric>(
              segments: const [
                ButtonSegment(
                  value: ChartMetric.weight,
                  icon: Icon(Icons.fitness_center, size: 16),
                  label: Text('Вес (кг)', style: TextStyle(fontSize: 12)),
                ),
                ButtonSegment(
                  value: ChartMetric.reps,
                  icon: Icon(Icons.repeat, size: 16),
                  label: Text('Повторы', style: TextStyle(fontSize: 12)),
                ),
                ButtonSegment(
                  value: ChartMetric.tonnage,
                  icon: Icon(Icons.stacked_bar_chart, size: 16),
                  label: Text('Тоннаж', style: TextStyle(fontSize: 12)),
                ),
              ],
              selected: {_metric},
              onSelectionChanged: (val) {
                setState(() {
                  _metric = val.first;
                  _hoveredIndex = null;
                });
              },
            ),
            const SizedBox(height: 14),

            // Canvas Chart Container
            if (dataPoints.isEmpty)
              Container(
                height: 220,
                decoration: BoxDecoration(
                  color: cs.surfaceVariant.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Text(
                    'Пока нет данных для «$_selectedExercise».',
                    style: TextStyle(color: cs.outline),
                  ),
                ),
              )
            else
              Container(
                height: 230,
                padding: const EdgeInsets.fromLTRB(8, 14, 14, 8),
                decoration: BoxDecoration(
                  color: cs.surfaceVariant.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cs.outlineVariant.withOpacity(0.4)),
                ),
                child: LayoutBuilder(
                  builder: (ctx, constraints) {
                    return GestureDetector(
                      onTapDown: (details) {
                        final dx = details.localPosition.dx;
                        final step = constraints.maxWidth / (dataPoints.length <= 1 ? 1 : (dataPoints.length - 1));
                        final idx = (dx / step).round().clamp(0, dataPoints.length - 1);
                        setState(() => _hoveredIndex = idx);
                      },
                      child: CustomPaint(
                        size: Size(constraints.maxWidth, constraints.maxHeight),
                        painter: _ProgressChartPainter(
                          points: dataPoints,
                          primaryColor: cs.primary,
                          textColor: cs.onSurface,
                          gridColor: cs.outlineVariant.withOpacity(0.3),
                          hoveredIndex: _hoveredIndex,
                        ),
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),

            // Hovered / Selected Point Card
            if (_hoveredIndex != null && _hoveredIndex! < dataPoints.length) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: cs.primary.withOpacity(0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.touch_app, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${dataPoints[_hoveredIndex!].date}: $metricName ${dataPoints[_hoveredIndex!].value % 1 == 0 ? dataPoints[_hoveredIndex!].value.toInt() : dataPoints[_hoveredIndex!].value} $unit\nПодходы: ${dataPoints[_hoveredIndex!].rawItem.setsSummary}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Stats summary tiles
            if (dataPoints.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(
                    child: _buildChartStatTile(
                      cs: cs,
                      label: 'Старт (${dataPoints.first.date.substring(5)})',
                      value: '${minVal % 1 == 0 ? minVal.toInt() : minVal} $unit',
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _buildChartStatTile(
                      cs: cs,
                      label: 'Рекорд (🏆)',
                      value: '${maxVal % 1 == 0 ? maxVal.toInt() : maxVal} $unit',
                      isHighlight: true,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _buildChartStatTile(
                      cs: cs,
                      label: 'Прогресс',
                      value: deltaVal >= 0
                          ? '+${deltaVal % 1 == 0 ? deltaVal.toInt() : deltaVal} $unit'
                          : '${deltaVal % 1 == 0 ? deltaVal.toInt() : deltaVal} $unit',
                      color: deltaVal > 0 ? Colors.greenAccent.shade700 : (deltaVal < 0 ? Colors.redAccent : null),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],

            // All training entries for this exercise list
            const Text('Все тренировки упражнения:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 6),
            ...dataPoints.reversed.map((p) {
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.surfaceVariant.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 86,
                      child: Text(p.date, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                    Expanded(
                      child: Text(p.rawItem.setsSummary, style: const TextStyle(fontSize: 12)),
                    ),
                    Text(
                      '${p.value % 1 == 0 ? p.value.toInt() : p.value} $unit',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: cs.primary),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildChartStatTile({
    required ColorScheme cs,
    required String label,
    required String value,
    bool isHighlight = false,
    Color? color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: BoxDecoration(
        color: isHighlight ? Colors.amber.withOpacity(0.12) : cs.surfaceVariant.withOpacity(0.4),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isHighlight ? Colors.amber.withOpacity(0.5) : cs.outlineVariant.withOpacity(0.3)),
      ),
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 10, color: isHighlight ? Colors.amber : Colors.grey)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: color ?? (isHighlight ? Colors.amber : null),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _ChartPoint {
  final String date;
  final double value;
  final WorkoutItem rawItem;
  _ChartPoint({required this.date, required this.value, required this.rawItem});
}

class _ProgressChartPainter extends CustomPainter {
  final List<_ChartPoint> points;
  final Color primaryColor;
  final Color textColor;
  final Color gridColor;
  final int? hoveredIndex;

  _ProgressChartPainter({
    required this.points,
    required this.primaryColor,
    required this.textColor,
    required this.gridColor,
    this.hoveredIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    final leftPad = 40.0;
    final bottomPad = 24.0;
    final topPad = 22.0;
    final rightPad = 16.0;

    final w = size.width - leftPad - rightPad;
    final h = size.height - topPad - bottomPad;

    // Find raw min and max
    double rawMin = points.first.value;
    double rawMax = points.first.value;
    for (final p in points) {
      if (p.value < rawMin) rawMin = p.value;
      if (p.value > rawMax) rawMax = p.value;
    }

    // Compute clean human-readable Y-axis ticks (no ugly 7.3 / 9.3 values)
    const niceSteps = <double>[
      0.5, 1, 2, 2.5, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000, 10000
    ];

    double step = 1.0;
    double minV;
    double maxV;
    int steps;

    if ((rawMax - rawMin).abs() < 0.001) {
      final targetStep = rawMax <= 15
          ? 1.0
          : (rawMax <= 60 ? 5.0 : (rawMax <= 200 ? 10.0 : rawMax * 0.1));
      step = niceSteps.firstWhere((s) => s >= targetStep, orElse: () => 1000.0);
      final base = (rawMin / step).floor() * step;
      minV = (base - step).clamp(0.0, double.infinity);
      maxV = base + step * 2;
      steps = ((maxV - minV) / step).round().clamp(2, 5);
      maxV = minV + step * steps;
    } else {
      final span = rawMax - rawMin;
      final targetStep = span / 3.5;
      step = niceSteps.firstWhere(
        (s) => s >= targetStep,
        orElse: () => (span / 3.5).ceilToDouble(),
      );
      minV = ((rawMin / step).floor() * step).clamp(0.0, double.infinity);
      maxV = (rawMax / step).ceil() * step;
      if (maxV - rawMax < step * 0.15) maxV += step;
      if (minV > 0 && rawMin - minV < step * 0.15) {
        minV = (minV - step).clamp(0.0, double.infinity);
      }
      steps = ((maxV - minV) / step).round().clamp(2, 6);
      if (steps > 6) {
        final idx = niceSteps.indexOf(step);
        if (idx != -1 && idx + 1 < niceSteps.length) {
          step = niceSteps[idx + 1];
          minV = ((rawMin / step).floor() * step).clamp(0.0, double.infinity);
          maxV = (rawMax / step).ceil() * step;
          steps = ((maxV - minV) / step).round().clamp(2, 6);
        }
      }
      maxV = minV + step * steps;
    }

    String fmtAxisVal(double v) {
      final rounded = (v * 10).round() / 10.0;
      if (rounded >= 10000) return '${(rounded / 1000).toStringAsFixed(0)}k';
      if (rounded >= 1000) {
        final k = rounded / 1000.0;
        return k % 1 == 0 ? '${k.toInt()}k' : '${k.toStringAsFixed(1)}k';
      }
      return rounded % 1 == 0 ? rounded.toInt().toString() : rounded.toStringAsFixed(1);
    }

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    final textStyle = TextStyle(color: textColor.withOpacity(0.65), fontSize: 10);

    // Draw horizontal grid lines on exact nice tick values
    for (int i = 0; i <= steps; i++) {
      final yVal = minV + step * i;
      final yPos = topPad + h - (h * (i / steps));
      canvas.drawLine(Offset(leftPad, yPos), Offset(size.width - rightPad, yPos), gridPaint);

      final valStr = fmtAxisVal(yVal);
      final tp = TextPainter(
        text: TextSpan(text: valStr, style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 5, yPos - tp.height / 2));
    }

    // Coordinates of points
    final count = points.length;
    final coords = <Offset>[];
    for (int i = 0; i < count; i++) {
      final x = count <= 1 ? (leftPad + w / 2) : (leftPad + (w / (count - 1)) * i);
      final ratio = (points[i].value - minV) / (maxV - minV);
      final y = topPad + h - (h * ratio);
      coords.add(Offset(x, y));
    }

    // Draw gradient fill under area
    final path = Path();
    path.moveTo(coords.first.dx, topPad + h);
    for (final c in coords) {
      path.lineTo(c.dx, c.dy);
    }
    path.lineTo(coords.last.dx, topPad + h);
    path.close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [primaryColor.withOpacity(0.35), primaryColor.withOpacity(0.0)],
      ).createShader(Rect.fromLTWH(leftPad, topPad, w, h));
    canvas.drawPath(path, fillPaint);

    // Draw chart line
    final linePaint = Paint()
      ..color = primaryColor
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final linePath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (int i = 1; i < coords.length; i++) {
      linePath.lineTo(coords[i].dx, coords[i].dy);
    }
    canvas.drawPath(linePath, linePaint);

    // Draw date labels on bottom
    for (int i = 0; i < count; i++) {
      // Show first, last, and every other date if many
      final shouldShow = count <= 7 || i == 0 || i == count - 1 || i % 2 == 0;
      if (shouldShow) {
        final dStr = points[i].date.length >= 10 ? points[i].date.substring(5) : points[i].date;
        final tp = TextPainter(
          text: TextSpan(text: dStr, style: textStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(coords[i].dx - tp.width / 2, size.height - bottomPad + 4));
      }
    }

    // Find highest peak point
    double peakVal = -1;
    int peakIdx = -1;
    for (int i = 0; i < count; i++) {
      if (points[i].value > peakVal) {
        peakVal = points[i].value;
        peakIdx = i;
      }
    }

    // Draw dots
    for (int i = 0; i < count; i++) {
      final c = coords[i];
      final isHovered = hoveredIndex == i;
      final isPeak = peakIdx == i && count > 1;

      final dotColor = isPeak ? Colors.amber : primaryColor;

      // Outer ring
      final outerPaint = Paint()
        ..color = isHovered ? Colors.white : dotColor
        ..style = PaintingStyle.fill;
      canvas.drawCircle(c, isHovered ? 6.0 : (isPeak ? 5.0 : 4.0), outerPaint);

      // Inner center
      final innerPaint = Paint()
        ..color = isPeak ? Colors.black : Colors.white
        ..style = PaintingStyle.fill;
      canvas.drawCircle(c, isHovered ? 3.0 : 2.0, innerPaint);

      // Show exact numeric value label above dots (all if <= 8 points, else key points)
      final showValLabel = count <= 8 || isHovered || isPeak || i == 0 || i == count - 1;
      if (showValLabel) {
        final vStr = fmtAxisVal(points[i].value);
        final valStyle = TextStyle(
          color: isHovered || isPeak ? primaryColor : textColor.withOpacity(0.85),
          fontSize: isHovered ? 11 : 9.5,
          fontWeight: isHovered || isPeak ? FontWeight.bold : FontWeight.w600,
        );
        final vtp = TextPainter(
          text: TextSpan(text: vStr, style: valStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        final dx = (c.dx - vtp.width / 2).clamp(leftPad, size.width - rightPad - vtp.width);
        final dy = (c.dy - vtp.height - 7).clamp(2.0, topPad + h - vtp.height);
        vtp.paint(canvas, Offset(dx, dy));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ProgressChartPainter old) =>
      old.points != points || old.hoveredIndex != hoveredIndex || old.primaryColor != primaryColor;
}


// ==================== КАЛЬКУЛЯТОР 1RM И РАЗМИНКИ ====================

class _ExerciseSetOption {
  final String label;
  final double weight;
  final double reps;
  const _ExerciseSetOption({
    required this.label,
    required this.weight,
    required this.reps,
  });
}

class OneRmCalculatorSheet extends StatefulWidget {
  final double? initialWeight;
  final double? initialReps;
  final String? exerciseName;

  const OneRmCalculatorSheet({
    super.key,
    this.initialWeight,
    this.initialReps,
    this.exerciseName,
  });

  static Future<void> open(
    BuildContext context, {
    double? initialWeight,
    double? initialReps,
    String? exerciseName,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => OneRmCalculatorSheet(
        initialWeight: initialWeight,
        initialReps: initialReps,
        exerciseName: exerciseName,
      ),
    );
  }

  @override
  State<OneRmCalculatorSheet> createState() => _OneRmCalculatorSheetState();
}

class _OneRmCalculatorSheetState extends State<OneRmCalculatorSheet> {
  static const String _manualKey = '';
  late final TextEditingController _weightCtrl;
  late final TextEditingController _repsCtrl;
  int _formulaIndex = 0; // 0 = Эпли, 1 = Бжицки, 2 = Среднее
  bool _roundToPlates = true;
  late String _selectedExercise;
  late final List<String> _allExercises;
  late final Map<String, List<_ExerciseSetOption>> _setsByExercise;

  @override
  void initState() {
    super.initState();
    _setsByExercise = _collectExerciseSets();

    final exSet = <String>{};
    for (final w in LocalStore.instance.workouts) {
      final n = w.exercise.trim();
      if (n.isNotEmpty) exSet.add(n);
    }
    for (final q in LocalStore.instance.quickExercises) {
      final n = q.trim();
      if (n.isNotEmpty) exSet.add(n);
    }
    if (widget.exerciseName != null && widget.exerciseName!.trim().isNotEmpty) {
      exSet.add(widget.exerciseName!.trim());
    }
    _allExercises = exSet.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    _selectedExercise = (widget.exerciseName != null &&
            widget.exerciseName!.trim().isNotEmpty &&
            _allExercises.contains(widget.exerciseName!.trim()))
        ? widget.exerciseName!.trim()
        : _manualKey;

    double initW = widget.initialWeight ?? 60.0;
    double initR = widget.initialReps ?? 8.0;

    if (widget.initialWeight == null && _selectedExercise.isNotEmpty) {
      final opts = _setsByExercise[_selectedExercise];
      if (opts != null && opts.isNotEmpty) {
        initW = opts.first.weight;
        initR = opts.first.reps;
      }
    }

    _weightCtrl = TextEditingController(text: _fmtNum(initW));
    _repsCtrl = TextEditingController(text: _fmtNum(initR));
  }

  @override
  void dispose() {
    _weightCtrl.dispose();
    _repsCtrl.dispose();
    super.dispose();
  }

  Map<String, List<_ExerciseSetOption>> _collectExerciseSets() {
    final grouped = <String, List<WorkoutItem>>{};
    for (final w in LocalStore.instance.workouts) {
      final name = w.exercise.trim();
      if (name.isEmpty) continue;
      grouped.putIfAbsent(name, () => []).add(w);
    }

    final result = <String, List<_ExerciseSetOption>>{};
    for (final entry in grouped.entries) {
      final list = List<WorkoutItem>.from(entry.value)
        ..sort((a, b) {
          final cmp = b.date.compareTo(a.date);
          return cmp != 0 ? cmp : b.updatedAt.compareTo(a.updatedAt);
        });

      final options = <_ExerciseSetOption>[];
      final seenKeys = <String>{};

      // 1. Best 1RM set
      WorkoutSet? bestSet;
      double bestRm = 0.0;
      for (final w in list) {
        final bs = w.bestOneRmSet;
        if (bs != null) {
          final rm = WorkoutItem.calcOneRmEpley(bs.weight, bs.reps);
          if (rm > bestRm) {
            bestRm = rm;
            bestSet = bs;
          }
        }
      }
      if (bestSet != null) {
        final k = '${bestSet.weight}_${bestSet.reps}';
        seenKeys.add(k);
        options.add(_ExerciseSetOption(
          label: 'Рекорд: ${_fmtNum(bestSet.weight)}/${_fmtNum(bestSet.reps)}',
          weight: bestSet.weight,
          reps: bestSet.reps,
        ));
      }

      // 2. Recent distinct weighted sets from last workouts
      for (final w in list.take(5)) {
        for (final s in w.setsList) {
          if (s.weight <= 0 || s.reps <= 0) continue;
          final k = '${s.weight}_${s.reps}';
          if (seenKeys.add(k)) {
            options.add(_ExerciseSetOption(
              label: '${_fmtNum(s.weight)}/${_fmtNum(s.reps)}',
              weight: s.weight,
              reps: s.reps,
            ));
            if (options.length >= 6) break;
          }
        }
        if (options.length >= 6) break;
      }

      if (options.isNotEmpty) {
        result[entry.key] = options;
      }
    }
    return result;
  }

  String _fmtNum(double v) => v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

  double _parseDouble(String s) => double.tryParse(s.trim().replaceAll(',', '.')) ?? 0.0;

  double _calcOneRm(double weight, double reps) {
    if (weight <= 0 || reps <= 0) return 0.0;
    if (reps <= 1.0) return weight;
    final epley = weight * (1.0 + reps / 30.0);
    final brzycki = reps < 36.0 ? (weight * 36.0 / (37.0 - reps)) : epley;
    if (_formulaIndex == 0) return epley;
    if (_formulaIndex == 1) return brzycki;
    return (epley + brzycki) / 2.0;
  }

  double _applyRounding(double kg) {
    if (!_roundToPlates) return kg;
    return (kg / 2.5).round() * 2.5;
  }

  void _stepWeight(double delta) {
    final cur = _parseDouble(_weightCtrl.text);
    final next = (cur + delta).clamp(0.0, 999.0);
    setState(() {
      _weightCtrl.text = _fmtNum(next);
    });
  }

  void _stepReps(double delta) {
    final cur = _parseDouble(_repsCtrl.text);
    final next = (cur + delta).clamp(1.0, 50.0);
    setState(() {
      _repsCtrl.text = _fmtNum(next);
    });
  }

  void _onExerciseSelected(String val) {
    setState(() {
      _selectedExercise = val;
      if (val.isNotEmpty) {
        final opts = _setsByExercise[val];
        if (opts != null && opts.isNotEmpty) {
          _weightCtrl.text = _fmtNum(opts.first.weight);
          _repsCtrl.text = _fmtNum(opts.first.reps);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final weight = _parseDouble(_weightCtrl.text);
    final reps = _parseDouble(_repsCtrl.text);
    final rawOneRm = _calcOneRm(weight, reps);
    final displayOneRm = _roundToPlates ? _applyRounding(rawOneRm) : rawOneRm;
    final exerciseSets = _selectedExercise.isNotEmpty
        ? (_setsByExercise[_selectedExercise] ?? const <_ExerciseSetOption>[])
        : const <_ExerciseSetOption>[];

    const zones = <Map<String, dynamic>>[
      {'pct': 100, 'reps': '1 повт.', 'zone': 'Максимум', 'minR': 1, 'maxR': 1},
      {'pct': 95, 'reps': '2 повт.', 'zone': 'Макс. сила', 'minR': 2, 'maxR': 2},
      {'pct': 90, 'reps': '3–4 повт.', 'zone': 'Сила', 'minR': 3, 'maxR': 4},
      {'pct': 85, 'reps': '5–6 повт.', 'zone': 'Сила / Масса', 'minR': 5, 'maxR': 6},
      {'pct': 80, 'reps': '7–8 повт.', 'zone': 'Гипертрофия', 'minR': 7, 'maxR': 8},
      {'pct': 75, 'reps': '9–10 повт.', 'zone': 'Масса', 'minR': 9, 'maxR': 10},
      {'pct': 70, 'reps': '11–12 повт.', 'zone': 'Объём', 'minR': 11, 'maxR': 12},
      {'pct': 60, 'reps': '15+ повт.', 'zone': 'Выносливость', 'minR': 13, 'maxR': 99},
    ];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      maxChildSize: 0.96,
      minChildSize: 0.5,
      builder: (ctx, scrollCtrl) => SingleChildScrollView(
        controller: scrollCtrl,
        padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).viewInsets.bottom + 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.calculate_rounded, color: cs.onPrimaryContainer, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Калькулятор 1RM',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        _selectedExercise.isNotEmpty
                            ? 'Упражнение: $_selectedExercise'
                            : 'Одноповторный максимум и разминка',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: cs.outline),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),

            const SizedBox(height: 12),

            // Exercise selector: ANY exercise or manual calculation
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withOpacity(0.5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cs.outlineVariant.withOpacity(0.5)),
              ),
              child: Row(
                children: [
                  Icon(Icons.fitness_center, size: 18, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _selectedExercise,
                        items: [
                          const DropdownMenuItem<String>(
                            value: _manualKey,
                            child: Text(
                              'Свой расчёт (любой вес)',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ),
                          ..._allExercises.map((ex) {
                            final hasData = _setsByExercise.containsKey(ex);
                            return DropdownMenuItem<String>(
                              value: ex,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      ex,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ),
                                  if (hasData)
                                    Text(
                                      _setsByExercise[ex]!.first.label.replaceFirst('Рекорд: ', ''),
                                      style: TextStyle(fontSize: 11, color: cs.outline),
                                    ),
                                ],
                              ),
                            );
                          }),
                        ],
                        onChanged: (val) {
                          if (val != null) _onExerciseSelected(val);
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Recorded sets chips for chosen exercise
            if (exerciseSets.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: exerciseSets.map((opt) {
                    final isActive =
                        (weight - opt.weight).abs() < 0.01 && (reps - opt.reps).abs() < 0.01;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        selected: isActive,
                        visualDensity: VisualDensity.compact,
                        label: Text(opt.label, style: const TextStyle(fontSize: 12)),
                        onSelected: (_) {
                          setState(() {
                            _weightCtrl.text = _fmtNum(opt.weight);
                            _repsCtrl.text = _fmtNum(opt.reps);
                          });
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],

            const SizedBox(height: 12),

            // Input Card
            Card(
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Рабочий вес (кг)',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.outline),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  _buildMiniStepper(cs, Icons.remove, () => _stepWeight(-2.5)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: TextField(
                                      controller: _weightCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                                        border: OutlineInputBorder(),
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _buildMiniStepper(cs, Icons.add, () => _stepWeight(2.5)),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Повторения',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.outline),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  _buildMiniStepper(cs, Icons.remove, () => _stepReps(-1)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: TextField(
                                      controller: _repsCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                                        border: OutlineInputBorder(),
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _buildMiniStepper(cs, Icons.add, () => _stepReps(1)),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            children: [
                              ChoiceChip(
                                label: const Text('Эпли', style: TextStyle(fontSize: 11)),
                                selected: _formulaIndex == 0,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => _formulaIndex = 0),
                              ),
                              ChoiceChip(
                                label: const Text('Бжицки', style: TextStyle(fontSize: 11)),
                                selected: _formulaIndex == 1,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => _formulaIndex = 1),
                              ),
                              ChoiceChip(
                                label: const Text('Среднее', style: TextStyle(fontSize: 11)),
                                selected: _formulaIndex == 2,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => _formulaIndex = 2),
                              ),
                            ],
                          ),
                        ),
                        FilterChip(
                          label: const Text('±2.5 кг', style: TextStyle(fontSize: 11)),
                          selected: _roundToPlates,
                          visualDensity: VisualDensity.compact,
                          onSelected: (v) => setState(() => _roundToPlates = v),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),

            // Hero Result Banner
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Text(
                    'РАСЧЁТНЫЙ МАКСИМУМ (1RM)',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 0.9,
                      fontWeight: FontWeight.w700,
                      color: cs.onPrimaryContainer.withOpacity(0.75),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    rawOneRm > 0 ? '${_fmtNum(displayOneRm)} кг' : '— кг',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                  if (rawOneRm > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      'База: ${_fmtNum(weight)} кг × ${_fmtNum(reps)} повт.'
                      '${_roundToPlates ? ' • Точно: ${rawOneRm.toStringAsFixed(1)} кг' : ''}',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onPrimaryContainer.withOpacity(0.8),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            if (rawOneRm > 0) ...[
              const SizedBox(height: 16),

              // Warmup Pyramid
              const Text(
                '🔥 Разминочная пирамида',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _buildWarmupCard(
                      cs: cs,
                      step: '50% • 10 повт.',
                      weight: '${_fmtNum(_applyRounding(rawOneRm * 0.50))} кг',
                      label: 'Разогрев',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildWarmupCard(
                      cs: cs,
                      step: '70% • 5 повт.',
                      weight: '${_fmtNum(_applyRounding(rawOneRm * 0.70))} кг',
                      label: 'Подводка',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildWarmupCard(
                      cs: cs,
                      step: '85% • 2 повт.',
                      weight: '${_fmtNum(_applyRounding(rawOneRm * 0.85))} кг',
                      label: 'Активация',
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // Working weights % table
              const Text(
                '📊 Таблица рабочих весов',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 8),
              Card(
                margin: EdgeInsets.zero,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                child: Column(
                  children: zones.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final z = entry.value;
                    final pct = z['pct'] as int;
                    final minR = z['minR'] as int;
                    final maxR = z['maxR'] as int;
                    final isCurrentZone = reps.round() >= minR && reps.round() <= maxR;
                    final zoneKg = _applyRounding(rawOneRm * pct / 100.0);

                    return Container(
                      decoration: BoxDecoration(
                        color: isCurrentZone ? cs.primaryContainer.withOpacity(0.4) : null,
                        border: idx < zones.length - 1
                            ? Border(bottom: BorderSide(color: cs.outlineVariant.withOpacity(0.35)))
                            : null,
                        borderRadius: idx == 0
                            ? const BorderRadius.vertical(top: Radius.circular(14))
                            : (idx == zones.length - 1
                                ? const BorderRadius.vertical(bottom: Radius.circular(14))
                                : null),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 46,
                            child: Text(
                              '$pct%',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: isCurrentZone ? cs.primary : cs.onSurface,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  z['zone'] as String,
                                  style: TextStyle(
                                    fontWeight: isCurrentZone ? FontWeight.bold : FontWeight.w500,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  z['reps'] as String,
                                  style: TextStyle(fontSize: 11, color: cs.outline),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${_fmtNum(zoneKg)} кг',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: isCurrentZone ? cs.primary : cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMiniStepper(ColorScheme cs, IconData icon, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 16),
      ),
    );
  }

  Widget _buildWarmupCard({
    required ColorScheme cs,
    required String step,
    required String weight,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withOpacity(0.4)),
      ),
      child: Column(
        children: [
          Text(
            step,
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: cs.outline),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            weight,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: cs.primary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 11),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
