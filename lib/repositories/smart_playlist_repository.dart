import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'song_repository.dart';

enum SmartPlaylistType {
  mostPlayed,
  recentlyAdded,
  forgottenGems,
  favoritesMix,
  longTracks,
  custom,
}

enum SmartRuleMatchMode {
  all,
  any,
}

enum SmartRuleField {
  artist,
  genre,
  minPlayCount,
  maxPlayCount,
  recentlyAdded,
  minDuration,
  favorite,
}

enum SmartRuleSortBy {
  playCountDesc,
  dateAddedDesc,
  titleAsc,
  durationDesc,
  lastPlayedDesc,
}

class SmartRuleCondition {
  const SmartRuleCondition({
    required this.field,
    this.textValue = '',
    this.intValue = 0,
    this.boolValue = true,
  });

  final SmartRuleField field;
  final String textValue;
  final int intValue;
  final bool boolValue;

  SmartRuleCondition copyWith({
    SmartRuleField? field,
    String? textValue,
    int? intValue,
    bool? boolValue,
  }) {
    return SmartRuleCondition(
      field: field ?? this.field,
      textValue: textValue ?? this.textValue,
      intValue: intValue ?? this.intValue,
      boolValue: boolValue ?? this.boolValue,
    );
  }

  Map<String, dynamic> toJson() => {
        'field': field.name,
        'textValue': textValue,
        'intValue': intValue,
        'boolValue': boolValue,
      };

  factory SmartRuleCondition.fromJson(Map<String, dynamic> json) {
    final fieldName = json['field'] as String? ?? SmartRuleField.artist.name;
    final field = SmartRuleField.values.firstWhere(
      (f) => f.name == fieldName,
      orElse: () => SmartRuleField.artist,
    );
    return SmartRuleCondition(
      field: field,
      textValue: json['textValue'] as String? ?? '',
      intValue: (json['intValue'] as num?)?.toInt() ?? 0,
      boolValue: json['boolValue'] as bool? ?? true,
    );
  }

  String describe() {
    return switch (field) {
      SmartRuleField.artist => 'Artist "${textValue.trim()}"',
      SmartRuleField.genre => 'Genre "${textValue.trim()}"',
      SmartRuleField.minPlayCount => 'Plays >= $intValue',
      SmartRuleField.maxPlayCount => 'Plays <= $intValue',
      SmartRuleField.recentlyAdded => 'Added last $intValue d',
      SmartRuleField.minDuration => 'Duration >= ${intValue}s',
      SmartRuleField.favorite => boolValue ? 'Favorites' : 'Non-favorites',
    };
  }
}

class SmartPlaylistRule {
  const SmartPlaylistRule({
    required this.id,
    required this.name,
    this.matchMode = SmartRuleMatchMode.all,
    this.conditions = const [],
    this.sortBy = SmartRuleSortBy.playCountDesc,
    this.limit = 50,
  });

  final String id;
  final String name;
  final SmartRuleMatchMode matchMode;
  final List<SmartRuleCondition> conditions;
  final SmartRuleSortBy sortBy;
  final int limit;

  SmartPlaylistRule copyWith({
    String? id,
    String? name,
    SmartRuleMatchMode? matchMode,
    List<SmartRuleCondition>? conditions,
    SmartRuleSortBy? sortBy,
    int? limit,
  }) {
    return SmartPlaylistRule(
      id: id ?? this.id,
      name: name ?? this.name,
      matchMode: matchMode ?? this.matchMode,
      conditions: conditions ?? this.conditions,
      sortBy: sortBy ?? this.sortBy,
      limit: limit ?? this.limit,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'matchMode': matchMode.name,
        'conditions': conditions.map((c) => c.toJson()).toList(),
        'sortBy': sortBy.name,
        'limit': limit,
      };

  factory SmartPlaylistRule.fromJson(Map<String, dynamic> json) {
    final matchName =
        json['matchMode'] as String? ?? SmartRuleMatchMode.all.name;
    final sortName =
        json['sortBy'] as String? ?? SmartRuleSortBy.playCountDesc.name;
    final rawConditions = json['conditions'] as List<dynamic>? ?? const [];
    return SmartPlaylistRule(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Custom Mix',
      matchMode: SmartRuleMatchMode.values.firstWhere(
        (m) => m.name == matchName,
        orElse: () => SmartRuleMatchMode.all,
      ),
      conditions: rawConditions
          .whereType<Map<String, dynamic>>()
          .map(SmartRuleCondition.fromJson)
          .toList(),
      sortBy: SmartRuleSortBy.values.firstWhere(
        (s) => s.name == sortName,
        orElse: () => SmartRuleSortBy.playCountDesc,
      ),
      limit: ((json['limit'] as num?)?.toInt() ?? 50).clamp(1, 500),
    );
  }

  String get summary {
    if (conditions.isEmpty) return 'All playable tracks';
    final joiner = matchMode == SmartRuleMatchMode.all ? ' AND ' : ' OR ';
    return conditions.map((c) => c.describe()).join(joiner);
  }
}

class SmartPlaylist {
  const SmartPlaylist({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.songs,
    this.id,
    this.rule,
  });

  final SmartPlaylistType type;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Song> songs;
  final String? id;
  final SmartPlaylistRule? rule;

  bool get isCustom => type == SmartPlaylistType.custom;
}

class SmartPlaylistRepository {
  SmartPlaylistRepository(this._songRepository, {SharedPreferences? prefs})
      : _prefsOverride = prefs;

  final SongRepository _songRepository;
  final SharedPreferences? _prefsOverride;

  static const int _topLimit = 25;
  static const String customRulesPrefsKey = 'custom_smart_playlist_rules_v1';

  Future<SharedPreferences> _getPrefs() async {
    return _prefsOverride ?? await SharedPreferences.getInstance();
  }

  /// SQL predicate that filters out broken/corrupted tracks (zero/negative
  /// duration or blank file path).
  static Expression<bool> _validTrackExpr($MusicSongsTable t) {
    return t.duration.isBiggerThanValue(0) &
        const CustomExpression<bool>("TRIM(file_path) <> ''");
  }

  Future<List<Song>> _query(
    void Function(SimpleSelectStatement<$MusicSongsTable, MusicSong> q) build,
  ) async {
    final db = _songRepository.database;
    final query = db.select(db.musicSongs);
    build(query);
    final rows = await query.get();
    return rows.map(Song.fromDriftRow).toList();
  }

  /// Loads persisted custom SmartPlaylistRules from SharedPreferences.
  Future<List<SmartPlaylistRule>> getCustomRules() async {
    try {
      final prefs = await _getPrefs();
      final raw = prefs.getString(customRulesPrefsKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(SmartPlaylistRule.fromJson)
          .where((r) => r.id.isNotEmpty && r.name.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _persistCustomRules(List<SmartPlaylistRule> rules) async {
    final prefs = await _getPrefs();
    final encoded = jsonEncode(rules.map((r) => r.toJson()).toList());
    await prefs.setString(customRulesPrefsKey, encoded);
  }

  /// Creates or updates a custom [SmartPlaylistRule].
  Future<void> saveCustomRule(SmartPlaylistRule rule) async {
    final existing = List<SmartPlaylistRule>.from(await getCustomRules());
    final idx = existing.indexWhere((r) => r.id == rule.id);
    if (idx >= 0) {
      existing[idx] = rule;
    } else {
      existing.add(rule);
    }
    await _persistCustomRules(existing);
  }

  /// Deletes a custom [SmartPlaylistRule] by [ruleId].
  Future<void> deleteCustomRule(String ruleId) async {
    final existing = await getCustomRules();
    final filtered = existing.where((r) => r.id != ruleId).toList();
    await _persistCustomRules(filtered);
  }

  Expression<bool>? _buildConditionExpr(
    $MusicSongsTable t,
    SmartRuleCondition cond,
    DateTime now,
  ) {
    switch (cond.field) {
      case SmartRuleField.artist:
        final trimmed = cond.textValue.trim();
        if (trimmed.isEmpty) return null;
        final pattern = SongRepository.escapeLikePattern(trimmed.toLowerCase());
        return t.artist.lower().like(pattern, escapeChar: r'\');
      case SmartRuleField.genre:
        final trimmed = cond.textValue.trim();
        if (trimmed.isEmpty) return null;
        final pattern = SongRepository.escapeLikePattern(trimmed.toLowerCase());
        return t.genre.lower().like(pattern, escapeChar: r'\');
      case SmartRuleField.minPlayCount:
        return t.playCount.isBiggerOrEqualValue(cond.intValue < 0 ? 0 : cond.intValue);
      case SmartRuleField.maxPlayCount:
        return t.playCount.isSmallerOrEqualValue(cond.intValue < 0 ? 0 : cond.intValue);
      case SmartRuleField.recentlyAdded:
        final days = cond.intValue.clamp(1, 36500);
        final cutoff = now.subtract(Duration(days: days));
        return t.dateAdded.isBiggerOrEqualValue(cutoff);
      case SmartRuleField.minDuration:
        final seconds = cond.intValue < 0 ? 0 : cond.intValue;
        return t.duration.isBiggerOrEqualValue(seconds * 1000);
      case SmartRuleField.favorite:
        return t.isFavorite.equals(cond.boolValue);
    }
  }

  /// Evaluates a [SmartPlaylistRule] directly in SQLite via Drift WHERE /
  /// ORDER BY / LIMIT while automatically excluding broken tracks.
  Future<List<Song>> evaluateRule(
    SmartPlaylistRule rule, {
    DateTime? nowOverride,
  }) async {
    final now = nowOverride ?? DateTime.now();
    final safeLimit = rule.limit.clamp(1, 500);

    return _query((q) {
      q.where((t) {
        final valid = _validTrackExpr(t);
        final exprs = <Expression<bool>>[];
        for (final cond in rule.conditions) {
          final expr = _buildConditionExpr(t, cond, now);
          if (expr != null) {
            exprs.add(expr);
          }
        }
        if (exprs.isEmpty) {
          return valid;
        }
        final combined = rule.matchMode == SmartRuleMatchMode.all
            ? Expression.and(exprs)
            : Expression.or(exprs);
        return valid & combined;
      });

      q.orderBy([
        (t) => switch (rule.sortBy) {
              SmartRuleSortBy.playCountDesc => OrderingTerm(
                  expression: t.playCount,
                  mode: OrderingMode.desc,
                ),
              SmartRuleSortBy.dateAddedDesc => OrderingTerm(
                  expression: t.dateAdded,
                  mode: OrderingMode.desc,
                ),
              SmartRuleSortBy.titleAsc => OrderingTerm(
                  expression: t.title,
                  mode: OrderingMode.asc,
                ),
              SmartRuleSortBy.durationDesc => OrderingTerm(
                  expression: t.duration,
                  mode: OrderingMode.desc,
                ),
              SmartRuleSortBy.lastPlayedDesc => OrderingTerm(
                  expression: t.lastPlayed,
                  mode: OrderingMode.desc,
                  nulls: NullsOrder.last,
                ),
            },
        (t) => OrderingTerm(expression: t.title, mode: OrderingMode.asc),
      ]);

      q.limit(safeLimit);
    });
  }

  /// Builds every built-in and custom smart playlist with targeted SQL queries
  /// (WHERE / ORDER BY / LIMIT) instead of loading the whole library into RAM.
  Future<List<SmartPlaylist>> getSmartPlaylists() async {
    final db = _songRepository.database;
    final customRules = await getCustomRules();

    final totalRow = await db.customSelect(
      "SELECT COUNT(*) AS c FROM music_songs WHERE duration > 0 AND TRIM(file_path) <> ''",
      readsFrom: {db.musicSongs},
    ).getSingle();
    final validCount = totalRow.read<int>('c');

    final playlists = <SmartPlaylist>[];

    // Custom user-defined smart playlists first so edits appear prominently.
    for (final rule in customRules) {
      final matched = await evaluateRule(rule);
      playlists.add(
        SmartPlaylist(
          id: rule.id,
          rule: rule,
          type: SmartPlaylistType.custom,
          title: rule.name,
          subtitle: '${matched.length} tracks • ${rule.summary}',
          icon: Icons.auto_fix_high_rounded,
          songs: matched,
        ),
      );
    }

    if (validCount == 0) return playlists;

    final mostPlayed = await _query(
      (q) => q
        ..where((t) => _validTrackExpr(t) & t.playCount.isBiggerThanValue(0))
        ..orderBy([
          (t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.desc),
        ])
        ..limit(_topLimit),
    );

    final recentlyAdded = await _query(
      (q) => q
        ..where(_validTrackExpr)
        ..orderBy([
          (t) => OrderingTerm(expression: t.dateAdded, mode: OrderingMode.desc),
        ])
        ..limit(_topLimit),
    );

    final forgottenGems = await _query(
      (q) => q
        ..where(_validTrackExpr)
        ..orderBy([
          (t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.asc),
          (t) => OrderingTerm(
                expression: t.lastPlayed,
                mode: OrderingMode.asc,
                nulls: NullsOrder.first,
              ),
        ])
        ..limit(_topLimit),
    );

    final favorites = await _query(
      (q) => q
        ..where((t) => _validTrackExpr(t) & t.isFavorite.equals(true))
        ..orderBy([
          (t) => OrderingTerm(expression: t.title, mode: OrderingMode.asc),
        ]),
    );

    final longTracks = await _query(
      (q) => q
        ..where(
          (t) => _validTrackExpr(t) & t.duration.isBiggerOrEqualValue(300000),
        )
        ..orderBy([
          (t) => OrderingTerm(expression: t.duration, mode: OrderingMode.desc),
        ]),
    );

    if (mostPlayed.isNotEmpty) {
      playlists.add(
        SmartPlaylist(
          type: SmartPlaylistType.mostPlayed,
          title: 'Top 25 Most Played',
          subtitle: '${mostPlayed.length} tracks',
          icon: Icons.trending_up_rounded,
          songs: mostPlayed,
        ),
      );
    }
    playlists.add(
      SmartPlaylist(
        type: SmartPlaylistType.recentlyAdded,
        title: 'Recently Added',
        subtitle: '${recentlyAdded.length} tracks',
        icon: Icons.new_releases_rounded,
        songs: recentlyAdded,
      ),
    );
    playlists.add(
      SmartPlaylist(
        type: SmartPlaylistType.forgottenGems,
        title: 'Forgotten Gems',
        subtitle: '${forgottenGems.length} tracks',
        icon: Icons.auto_awesome_rounded,
        songs: forgottenGems,
      ),
    );
    if (favorites.isNotEmpty) {
      playlists.add(
        SmartPlaylist(
          type: SmartPlaylistType.favoritesMix,
          title: 'Favorites Mix',
          subtitle: '${favorites.length} tracks',
          icon: Icons.favorite_rounded,
          songs: favorites,
        ),
      );
    }
    if (longTracks.isNotEmpty) {
      playlists.add(
        SmartPlaylist(
          type: SmartPlaylistType.longTracks,
          title: 'Long Tracks (5+ min)',
          subtitle: '${longTracks.length} tracks',
          icon: Icons.timer_rounded,
          songs: longTracks,
        ),
      );
    }

    return playlists;
  }
}
