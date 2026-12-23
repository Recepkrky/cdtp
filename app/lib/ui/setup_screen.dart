import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../vision/config_repository.dart';
import '../vision/field_config.dart';

/// Test alanı ölçüleri, işaretleyici düzeni (Üst Tek / 4 Yan), kamera paralaks
/// ölçüleri (C, H, h) ve şarj istasyonu konumu ekranı.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.repository});

  final ConfigRepository repository;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _formKey = GlobalKey<FormState>();

  late FieldConfig _initial;
  late TrackingMethod _trackingMethod;
  late MarkerMountMode _mountMode;
  late final TextEditingController _widthCtrl;
  late final TextEditingController _depthCtrl;
  late final TextEditingController _markerSizeCtrl;
  late final TextEditingController _markerHeightCtrl;
  late final TextEditingController _topFwdCtrl;
  late final TextEditingController _topLeftCtrl;
  late final TextEditingController _headHalfLenCtrl;
  late final TextEditingController _headHalfWidCtrl;
  late final TextEditingController _camXCtrl;
  late final TextEditingController _camYCtrl;
  late final TextEditingController _camHCtrl;
  late final TextEditingController _stationXCtrl;
  late final TextEditingController _stationYCtrl;

  @override
  void initState() {
    super.initState();
    _initial = widget.repository.config;
    _trackingMethod = _initial.trackingMethod;
    _mountMode = _initial.mountMode;
    _widthCtrl = TextEditingController(text: _fmt(_initial.widthCm));
    _depthCtrl = TextEditingController(text: _fmt(_initial.depthCm));
    _markerSizeCtrl = TextEditingController(text: _fmt(_initial.robotMarkerSizeCm));
    _markerHeightCtrl = TextEditingController(
      text: _initial.markerHeightCm > 0 ? _fmt(_initial.markerHeightCm) : '',
    );
    _topFwdCtrl = TextEditingController(text: _fmt(_initial.topOffsetForwardCm));
    _topLeftCtrl = TextEditingController(text: _fmt(_initial.topOffsetLeftCm));
    _headHalfLenCtrl = TextEditingController(text: _fmt(_initial.headHalfLengthCm));
    _headHalfWidCtrl = TextEditingController(text: _fmt(_initial.headHalfWidthCm));
    _camXCtrl = TextEditingController(text: _fmt(_initial.cameraFloorCm?.x));
    _camYCtrl = TextEditingController(text: _fmt(_initial.cameraFloorCm?.y));
    _camHCtrl = TextEditingController(text: _fmt(_initial.cameraHeightCm));
    _stationXCtrl = TextEditingController(text: _fmt(_initial.stationOverrideCm?.x));
    _stationYCtrl = TextEditingController(text: _fmt(_initial.stationOverrideCm?.y));
  }

  @override
  void dispose() {
    for (final c in [
      _widthCtrl,
      _depthCtrl,
      _markerSizeCtrl,
      _markerHeightCtrl,
      _topFwdCtrl,
      _topLeftCtrl,
      _headHalfLenCtrl,
      _headHalfWidCtrl,
      _camXCtrl,
      _camYCtrl,
      _camHCtrl,
      _stationXCtrl,
      _stationYCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _fmt(double? value) {
    if (value == null) return '';
    return value == value.roundToDouble()
        ? value.toInt().toString()
        : value.toStringAsFixed(1);
  }

  static double? _parse(String? raw) {
    final cleaned = (raw ?? '').trim().replaceAll(',', '.');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  String? _validateNumber(
    String? raw, {
    bool required = false,
    bool positive = false,
    bool nonNegative = false,
  }) {
    final text = (raw ?? '').trim();
    if (text.isEmpty) return required ? 'Gerekli' : null;
    final value = _parse(text);
    if (value == null) return 'Geçerli bir sayı girin';
    if (positive && value <= 0) return 'Sıfırdan büyük olmalı';
    if (nonNegative && value < 0) return 'Negatif olamaz';
    return null;
  }

  String? _validateCameraField(String? raw, {bool positive = false}) {
    final base = _validateNumber(raw, positive: positive);
    if (base != null) return base;
    final anyFilled = [
      _camXCtrl,
      _camYCtrl,
      _camHCtrl,
    ].any((c) => c.text.trim().isNotEmpty);
    if (anyFilled && (raw ?? '').trim().isEmpty) {
      return 'C(x), C(y) ve H birlikte girilmeli';
    }
    return null;
  }

  String? _validateMarkerHeight(String? raw) {
    final base = _validateNumber(raw, nonNegative: true);
    if (base != null) return base;
    final h = _parse(raw);
    if (h == null || h == 0) return null;
    final size = _parse(_markerSizeCtrl.text) ?? 7.0;
    final camH = _parse(_camHCtrl.text);
    final half = size / 2.0;
    if (_mountMode == MarkerMountMode.fourSides && h < half) {
      return 'Dik işaretleyici merkezi en az ${half.toStringAsFixed(1)} cm olmalı';
    }
    final topEdge = _mountMode == MarkerMountMode.fourSides ? h + half : h;
    if (camH != null && topEdge >= camH) {
      return 'İşaretleyici kamera yüksekliğinin (H) altında olmalı';
    }
    return null;
  }

  String? _validateStationField(String? raw) {
    final base = _validateNumber(raw);
    if (base != null) return base;
    final anyFilled = [
      _stationXCtrl,
      _stationYCtrl,
    ].any((c) => c.text.trim().isNotEmpty);
    if (anyFilled && (raw ?? '').trim().isEmpty) {
      return 'x ve y birlikte girilmeli';
    }
    return null;
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    final cx = _parse(_camXCtrl.text);
    final cy = _parse(_camYCtrl.text);
    final sx = _parse(_stationXCtrl.text);
    final sy = _parse(_stationYCtrl.text);

    final next = FieldConfig(
      widthCm: _parse(_widthCtrl.text)!,
      depthCm: _parse(_depthCtrl.text)!,
      trackingMethod: _trackingMethod,
      mountMode: _mountMode,
      robotMarkerSizeCm: _parse(_markerSizeCtrl.text) ?? 7.0,
      markerHeightCm: _parse(_markerHeightCtrl.text) ?? 0.0,
      topOffsetForwardCm: _parse(_topFwdCtrl.text) ?? 0.0,
      topOffsetLeftCm: _parse(_topLeftCtrl.text) ?? 0.0,
      headHalfLengthCm: _parse(_headHalfLenCtrl.text) ?? 6.0,
      headHalfWidthCm: _parse(_headHalfWidCtrl.text) ?? 8.0,
      primaryColor: _initial.primaryColor,
      frontTapeColor: _initial.frontTapeColor,
      cameraFloorCm: cx != null && cy != null ? Point(cx, cy) : null,
      cameraHeightCm: _parse(_camHCtrl.text),
      stationOverrideCm: sx != null && sy != null ? Point(sx, sy) : null,
    );

    widget.repository.save(next);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Kurulum ölçüleri kaydedildi')),
    );
    Navigator.of(context).pop();
  }

  void _resetDefaults() {
    widget.repository.resetToDefaults();
    final d = widget.repository.config;
    setState(() {
      _trackingMethod = d.trackingMethod;
      _mountMode = d.mountMode;
      _widthCtrl.text = _fmt(d.widthCm);
      _depthCtrl.text = _fmt(d.depthCm);
      _markerSizeCtrl.text = _fmt(d.robotMarkerSizeCm);
      _markerHeightCtrl.text = '';
      _topFwdCtrl.text = _fmt(d.topOffsetForwardCm);
      _topLeftCtrl.text = _fmt(d.topOffsetLeftCm);
      _headHalfLenCtrl.text = _fmt(d.headHalfLengthCm);
      _headHalfWidCtrl.text = _fmt(d.headHalfWidthCm);
      _camXCtrl.text = '';
      _camYCtrl.text = '';
      _camHCtrl.text = '';
      _stationXCtrl.text = '';
      _stationYCtrl.text = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kurulum Ölçüleri'),
        actions: [
          TextButton(
            onPressed: _resetDefaults,
            child: const Text('Sıfırla'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            _SectionHeader(
              title: 'Test Alanı (cm)',
              subtitle: 'ID 0 → ID 1 yönü ileri (+x), ID 0 → ID 3 yönü sol (+y).',
            ),
            Row(
              children: [
                Expanded(
                  child: _numField(
                    _widthCtrl,
                    label: 'Genişlik (0→1)',
                    validator: (v) => _validateNumber(v, required: true, positive: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _numField(
                    _depthCtrl,
                    label: 'Derinlik (0→3)',
                    validator: (v) => _validateNumber(v, required: true, positive: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const _SectionHeader(
              title: 'Takip Yöntemi',
              subtitle:
                  'ArUco ile en yüksek hassasiyet; ArUco\'suz modda ekrandan 4 köşe + mavi tabla rengi seçilir.',
            ),
            SegmentedButton<TrackingMethod>(
              segments: const [
                ButtonSegment(
                  value: TrackingMethod.aruco,
                  label: Text('ArUco'),
                  icon: Icon(Icons.qr_code_2),
                ),
                ButtonSegment(
                  value: TrackingMethod.colorTouch,
                  label: Text('ArUco\'suz (Renk)'),
                  icon: Icon(Icons.touch_app),
                ),
              ],
              selected: {_trackingMethod},
              onSelectionChanged: (sel) => setState(() => _trackingMethod = sel.first),
            ),
            if (_trackingMethod == TrackingMethod.aruco) ...[
              const SizedBox(height: 20),
              const _SectionHeader(
                title: 'Robot İşaretleyici Düzeni',
                subtitle:
                    'Üst tablada düz boş yer varsa "Üst Tek", ilaç kutusu üstü kapatıyorsa "4 Yan Yüz" seçin.',
              ),
              SegmentedButton<MarkerMountMode>(
                segments: const [
                  ButtonSegment(
                    value: MarkerMountMode.topFlat,
                    label: Text('Üst Tek (ID 10)'),
                    icon: Icon(Icons.crop_square),
                  ),
                  ButtonSegment(
                    value: MarkerMountMode.fourSides,
                    label: Text('4 Yan (10–13)'),
                    icon: Icon(Icons.view_in_ar),
                  ),
                ],
                selected: {_mountMode},
                onSelectionChanged: (selection) {
                  setState(() => _mountMode = selection.first);
                },
              ),
              const SizedBox(height: 12),
              if (_mountMode == MarkerMountMode.topFlat)
                Row(
                  children: [
                    Expanded(
                      child: _numField(
                        _topFwdCtrl,
                        label: 'İleri kayma dx (cm)',
                        helper: 'Merkezdeyse 0',
                        validator: (v) => _validateNumber(v),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _numField(
                        _topLeftCtrl,
                        label: 'Sol kayma dy (cm)',
                        helper: 'Merkezdeyse 0',
                        validator: (v) => _validateNumber(v),
                      ),
                    ),
                  ],
                )
              else ...[
                _numField(
                  _markerSizeCtrl,
                  label: 'Yan işaretleyici kenarı (cm)',
                  validator: (v) => _validateNumber(v, required: true, positive: true),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _numField(
                        _headHalfLenCtrl,
                        label: 'Ön/Arka yarı derinlik (cm)',
                        validator: (v) => _validateNumber(v, required: true, nonNegative: true),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _numField(
                        _headHalfWidCtrl,
                        label: 'Sol/Sağ yarı genişlik (cm)',
                        validator: (v) => _validateNumber(v, required: true, nonNegative: true),
                      ),
                    ),
                  ],
                ),
              ],
            ],
            const SizedBox(height: 20),
            const _SectionHeader(
              title: 'Paralaks Düzeltmesi (cm)',
              subtitle:
                  'Doğru mesafe ölçümü için telefon merceğinin yerdeki konumu C(x, y), yüksekliği H ve işaretleyici yüksekliği h girilir.',
            ),
            Row(
              children: [
                Expanded(
                  child: _numField(
                    _camXCtrl,
                    label: 'Kamera C(x)',
                    validator: (v) => _validateCameraField(v),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _numField(
                    _camYCtrl,
                    label: 'Kamera C(y)',
                    helper: 'Öndeyse negatif',
                    validator: (v) => _validateCameraField(v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _numField(
                    _camHCtrl,
                    label: 'Kamera yüksekliği H',
                    validator: (v) => _validateCameraField(v, positive: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _numField(
                    _markerHeightCtrl,
                    label: 'İşaretleyici yüksekliği h',
                    helper: 'Mavi plaka üstünün yerden yüksekliği',
                    validator: _validateMarkerHeight,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const _SectionHeader(
              title: 'Şarj İstasyonu Noktası (opsiyonel, cm)',
              subtitle:
                  'Boş bırakılırsa ID 0 – ID 3 kenarının ortası varsayılır.',
            ),
            Row(
              children: [
                Expanded(
                  child: _numField(
                    _stationXCtrl,
                    label: 'İstasyon x',
                    validator: _validateStationField,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _numField(
                    _stationYCtrl,
                    label: 'İstasyon y',
                    validator: _validateStationField,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: const Text('Ölçüleri Kaydet'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _numField(
    TextEditingController controller, {
    required String label,
    String? helper,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        border: const OutlineInputBorder(),
      ),
      validator: validator,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
