/// Kabul testindeki dört görev (Şartname 5.2, M-04).
enum MissionType {
  staticBalance(
    label: 'Statik Denge',
    moduleCode: 'A',
    summary: '30 sn düşmeden dengede kalmak',
  ),
  guidance(
    label: 'Robot Yönlendirmesi',
    moduleCode: 'B',
    summary: 'Doğru yön ve 0,8–1,2 m net mesafe',
  ),
  charging(
    label: 'Şarj Etme',
    moduleCode: 'C',
    summary: 'Şarj başlangıcının ve istasyona yerleşmenin tespiti',
  ),
  integrated(
    label: 'Bütünleşik Görev',
    moduleCode: 'E',
    summary: 'İlaç kutusunu düşürmeden taşıma ve şarja yerleşme (4 deneme)',
  );

  const MissionType({
    required this.label,
    required this.moduleCode,
    required this.summary,
  });

  final String label;
  final String moduleCode;
  final String summary;

  bool get requiresExpectedDirection => this == MissionType.guidance;

  String get autoFinishHint => switch (this) {
    MissionType.staticBalance => '30 sn dolunca test otomatik biter.',
    MissionType.guidance =>
      'Robot en az 80 cm ilerleyip 3 sn sabit durunca test otomatik biter.',
    MissionType.charging || MissionType.integrated =>
      'Şarj sinyali başladıktan 3 sn sonra (yerleşme ölçülüp) test otomatik biter.',
  };
}
