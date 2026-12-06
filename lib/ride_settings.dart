class RideLanguage {
  const RideLanguage(this.code, this.name, this.nativeName);

  final String code;
  final String name;
  final String nativeName;

  static const all = <RideLanguage>[
    RideLanguage('bn-BD', 'Bangla', 'বাংলা'),
    RideLanguage('de-DE', 'German', 'Deutsch'),
    RideLanguage('en-US', 'English', 'English'),
  ];

  static RideLanguage fromCode(String code) =>
      all.firstWhere((language) => language.code == code);

  String get label => '$name · $nativeName';
}

class RideSettings {
  const RideSettings({
    this.sourceCode = 'bn-BD',
    this.targetCode = 'en-US',
    this.level = 'A1-A2',
    this.attemptSeconds = 15,
    this.breakSeconds = 15,
  });

  final String sourceCode;
  final String targetCode;
  final String level;
  final int attemptSeconds;
  final int breakSeconds;

  RideLanguage get source => RideLanguage.fromCode(sourceCode);
  RideLanguage get target => RideLanguage.fromCode(targetCode);

  RideSettings copyWith({
    String? sourceCode,
    String? targetCode,
    String? level,
    int? attemptSeconds,
    int? breakSeconds,
  }) =>
      RideSettings(
        sourceCode: sourceCode ?? this.sourceCode,
        targetCode: targetCode ?? this.targetCode,
        level: level ?? this.level,
        attemptSeconds: attemptSeconds ?? this.attemptSeconds,
        breakSeconds: breakSeconds ?? this.breakSeconds,
      );

  Map<String, Object> toMap() => {
        'sourceCode': sourceCode,
        'targetCode': targetCode,
        'level': level,
        'attemptSeconds': attemptSeconds,
        'breakSeconds': breakSeconds,
      };

  factory RideSettings.fromMap(Map<dynamic, dynamic> map) => RideSettings(
        sourceCode: map['sourceCode'] as String? ?? 'bn-BD',
        targetCode: map['targetCode'] as String? ?? 'en-US',
        level: map['level'] as String? ?? 'A1-A2',
        attemptSeconds: map['attemptSeconds'] as int? ?? 15,
        breakSeconds: map['breakSeconds'] as int? ?? 15,
      );
}

class SentencePair {
  const SentencePair({required this.source, required this.target});

  final String source;
  final String target;
}
