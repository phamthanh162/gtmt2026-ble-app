import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  runApp(const GtmtApp());
}

class GtmtApp extends StatelessWidget {
  const GtmtApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GTMT 2026 - BLE & Indoor Positioning',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1E3A5F)),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

// ============================================================================
// BO LOC KALMAN 1D CHO RSSI (CAN BANG MUOT VA NHAY)
// ============================================================================
class Kalman1D {
  double x = -60.0;
  double p = 10.0;
  final double q;
  final double r;
  bool initialized = false;

  Kalman1D({this.q = 0.12, this.r = 4.0});

  double update(double z) {
    if (!initialized) {
      x = z;
      initialized = true;
      return x;
    }
    p = p + q;
    final k = p / (p + r);
    x = x + k * (z - x);
    p = (1.0 - k) * p;
    return x;
  }

  void reset() {
    initialized = false;
    p = 10.0;
  }
}

// ============================================================================
// MO HINH DU LIEU NODE CAM BIEN (KHOP VOI custom_adv.c)
// ============================================================================
class BeaconNode {
  final int nodeId;
  String name;
  double anchorX;
  double anchorY;

  double tempC = 0.0;
  double humRh = 0.0;
  int lux = 0;
  bool dhtOk = false;
  bool bhOk = false;
  int seq = 0;
  int txPower1m = -59;

  int rawRssi = -100;
  double filteredRssi = -100.0;
  double distanceM = 0.0;
  DateTime? lastSeen;
  final Kalman1D kalman = Kalman1D();

  BeaconNode({
    required this.nodeId,
    required this.name,
    required this.anchorX,
    required this.anchorY,
  });

  bool get isActive =>
      lastSeen != null && DateTime.now().difference(lastSeen!).inSeconds <= 8;

  void updateFromPayload(List<int> data, int rssi, double pathLossN, String advName) {
    if (data.length < 9) return;
    final id = data[0];
    if (id != nodeId) return;

    final statusSeq = data[1];
    seq = (statusSeq >> 4) & 0x0F;
    final status = statusSeq & 0x0F;
    dhtOk = (status & 0x01) != 0;
    bhOk = (status & 0x02) != 0;

    int rawTemp = data[2] | (data[3] << 8);
    if (rawTemp >= 32768) rawTemp -= 65536;
    tempC = rawTemp / 10.0;

    final rawHum = data[4] | (data[5] << 8);
    humRh = rawHum / 10.0;

    lux = data[6] | (data[7] << 8);

    int txPwr = data[8];
    if (txPwr >= 128) txPwr -= 256;
    if (txPwr < -20 && txPwr > -100) txPower1m = txPwr;

    if (advName.isNotEmpty) name = advName;

    rawRssi = rssi;
    filteredRssi = kalman.update(rssi.toDouble());
    distanceM = pow(10.0, (txPower1m - filteredRssi) / (10.0 * pathLossN)).toDouble();
    lastSeen = DateTime.now();
  }

  void recalcDistance(double pathLossN) {
    if (isActive) {
      distanceM = pow(10.0, (txPower1m - filteredRssi) / (10.0 * pathLossN)).toDouble();
    }
  }
}

// ============================================================================
// MAN HINH CHINH (2 TAB: CAM BIEN CAU 1 + DINH VI CAU 2)
// ============================================================================
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const int companyId = 0x02FF; // Silicon Labs

  int _tabIndex = 0;
  bool _isScanning = false;
  bool _demoMode = false;
  double _pathLossN = 2.5;
  double _mapSize = 4.0; // Mac dinh 4m x 4m phu hop phong lab
  String _statusText = 'Chưa quét BLE';

  Offset? _smoothPos;
  int? _currentRoom;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  Timer? _demoTimer;
  Timer? _uiTimer;

  final Map<int, BeaconNode> _nodes = {
    1: BeaconNode(nodeId: 1, name: 'GTMT_N1', anchorX: 0.0, anchorY: 0.0),
    2: BeaconNode(nodeId: 2, name: 'GTMT_N2', anchorX: 4.0, anchorY: 0.0),
    3: BeaconNode(nodeId: 3, name: 'GTMT_N3', anchorX: 2.0, anchorY: 4.0),
  };

  void _syncAnchorsToMapSize() {
    _nodes[1]!.anchorX = 0.0;
    _nodes[1]!.anchorY = 0.0;
    _nodes[2]!.anchorX = _mapSize;
    _nodes[2]!.anchorY = 0.0;
    _nodes[3]!.anchorX = _mapSize / 2.0;
    _nodes[3]!.anchorY = _mapSize;
  }

  @override
  void initState() {
    super.initState();
    _syncAnchorsToMapSize();
    _adapterSub = FlutterBluePlus.adapterState.listen((state) {
      if (state != BluetoothAdapterState.on && _isScanning) {
        _stopScan();
      }
    });
    // Cap nhat giao dien & vi tri dinh ky moi 500ms cho muot va chong giat
    _uiTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _updateSmoothedPosition();
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _adapterSub?.cancel();
    _demoTimer?.cancel();
    _uiTimer?.cancel();
    super.dispose();
  }

  Future<bool> _ensurePermissions() async {
    if (Platform.isAndroid) {
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
      final ok = statuses.values.every((s) => s.isGranted || s.isLimited);
      if (!ok) {
        setState(() => _statusText = 'Thiếu quyền Bluetooth / Vị trí trên Android');
        return false;
      }
    }
    return true;
  }

  Future<void> _startScan() async {
    if (!await _ensurePermissions()) return;

    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        final mfg = r.advertisementData.manufacturerData;
        if (mfg.containsKey(companyId)) {
          final payload = mfg[companyId]!;
          if (payload.length >= 9) {
            final id = payload[0];
            if (_nodes.containsKey(id)) {
              _nodes[id]!.updateFromPayload(
                payload,
                r.rssi,
                _pathLossN,
                r.advertisementData.advName,
              );
            }
          }
        }
      }
    });

    try {
      await FlutterBluePlus.startScan(
        continuousUpdates: true,
        androidUsesFineLocation: true,
      );
      setState(() {
        _isScanning = true;
        _statusText = 'Đang quét gói quảng bá BLE (0x02FF)...';
      });
    } catch (e) {
      setState(() => _statusText = 'Lỗi bật BLE: $e');
    }
  }

  Future<void> _stopScan() async {
    await FlutterBluePlus.stopScan();
    await _scanSub?.cancel();
    setState(() {
      _isScanning = false;
      _statusText = 'Đã dừng quét';
    });
  }

  void _emitDemoPackets() {
    final rng = Random();
    final baseRssi = {1: -73, 2: -64, 3: -70};
    final baseTemp = {1: 262, 2: 268, 3: 272};
    final baseHum = {1: 485, 2: 510, 3: 495};
    final baseLux = {1: 218, 2: 185, 3: 310};

    for (final id in [1, 2, 3]) {
      final n = _nodes[id]!;
      if (!n.isActive || n.name.startsWith('DEMO_')) {
        final simRssi = baseRssi[id]! + rng.nextInt(5) - 2;
        final simTemp = baseTemp[id]! + rng.nextInt(3) - 1;
        final simHum = baseHum[id]! + rng.nextInt(5) - 2;
        final simLux = baseLux[id]! + rng.nextInt(11) - 5;
        final payload = <int>[
          id,
          0x13,
          simTemp & 0xFF,
          (simTemp >> 8) & 0xFF,
          simHum & 0xFF,
          (simHum >> 8) & 0xFF,
          simLux & 0xFF,
          (simLux >> 8) & 0xFF,
          (-59) & 0xFF,
        ];
        n.updateFromPayload(payload, simRssi, _pathLossN, 'DEMO_N$id');
      }
    }
  }

  void _toggleDemoMode(bool val) {
    _demoTimer?.cancel();
    setState(() => _demoMode = val);
    if (val) {
      _emitDemoPackets();
      _updateSmoothedPosition();
      setState(() {});
      _demoTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        _emitDemoPackets();
      });
    }
  }

  // Ket hop Tam giac dac 2D (Trilateration) + Trong so nghich dao binh phuong (1/d^2)
  Offset? _computeRawPosition() {
    final n1 = _nodes[1]!;
    final n2 = _nodes[2]!;
    final n3 = _nodes[3]!;
    if (!n1.isActive || !n2.isActive || !n3.isActive) return null;

    final x1 = n1.anchorX, y1 = n1.anchorY, r1 = n1.distanceM;
    final x2 = n2.anchorX, y2 = n2.anchorY, r2 = n2.distanceM;
    final x3 = n3.anchorX, y3 = n3.anchorY, r3 = n3.distanceM;

    final w1 = 1.0 / pow(r1 + 0.25, 2);
    final w2 = 1.0 / pow(r2 + 0.25, 2);
    final w3 = 1.0 / pow(r3 + 0.25, 2);
    final wSum = w1 + w2 + w3;
    final wx = (w1 * x1 + w2 * x2 + w3 * x3) / wSum;
    final wy = (w1 * y1 + w2 * y2 + w3 * y3) / wSum;

    final a = 2 * (x2 - x1);
    final b = 2 * (y2 - y1);
    final c = r1 * r1 - r2 * r2 - x1 * x1 + x2 * x2 - y1 * y1 + y2 * y2;

    final d = 2 * (x3 - x2);
    final e = 2 * (y3 - y2);
    final f = r2 * r2 - r3 * r3 - x2 * x2 + x3 * x3 - y2 * y2 + y3 * y3;

    final det = a * e - b * d;
    if (det.abs() < 1e-6) {
      return Offset(wx.clamp(0.0, _mapSize), wy.clamp(0.0, _mapSize));
    }

    final tx = ((c * e - f * b) / det).clamp(0.0, _mapSize);
    final ty = ((a * f - d * c) / det).clamp(0.0, _mapSize);

    final x = (0.4 * tx + 0.6 * wx).clamp(0.0, _mapSize);
    final y = (0.4 * ty + 0.6 * wy).clamp(0.0, _mapSize);
    return Offset(x, y);
  }

  // Lam muot toa do 2D (EMA + Deadband) va chong nhay phong (Hysteresis)
  void _updateSmoothedPosition() {
    final raw = _computeRawPosition();
    if (raw == null) {
      _smoothPos = null;
      _currentRoom = null;
      return;
    }

    if (_smoothPos == null) {
      _smoothPos = raw;
    } else {
      const double alpha = 0.25;
      final nx = _smoothPos!.dx + alpha * (raw.dx - _smoothPos!.dx);
      final ny = _smoothPos!.dy + alpha * (raw.dy - _smoothPos!.dy);
      final distMove = sqrt(pow(nx - _smoothPos!.dx, 2) + pow(ny - _smoothPos!.dy, 2));
      if (distMove > 0.04) {
        _smoothPos = Offset(nx.clamp(0.0, _mapSize), ny.clamp(0.0, _mapSize));
      }
    }

    final p = _smoothPos!;
    final half = _mapSize / 2.0;
    const double margin = 0.25; // Vung tre 25cm chong nhay phong tai vach bien

    if (_currentRoom == null) {
      _currentRoom = _roomStrict(p, half);
    } else {
      bool stillInside = false;
      switch (_currentRoom) {
        case 1:
          stillInside = (p.dx <= half + margin) && (p.dy <= half + margin);
          break;
        case 2:
          stillInside = (p.dx >= half - margin) && (p.dy <= half + margin);
          break;
        case 3:
          stillInside = (p.dx <= half + margin) && (p.dy >= half - margin);
          break;
        case 4:
          stillInside = (p.dx >= half - margin) && (p.dy >= half - margin);
          break;
      }
      if (!stillInside) {
        _currentRoom = _roomStrict(p, half);
      }
    }
  }

  int _roomStrict(Offset pos, double half) {
    if (pos.dx <= half && pos.dy <= half) return 1;
    if (pos.dx > half && pos.dy <= half) return 2;
    if (pos.dx <= half && pos.dy > half) return 3;
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('GTMT 2026 BLE Monitor'),
        backgroundColor: const Color(0xFF1E3A5F),
        foregroundColor: Colors.white,
        actions: [
          Row(
            children: [
              const Text('Demo 3N', style: TextStyle(fontSize: 12)),
              Switch(
                value: _demoMode,
                onChanged: _toggleDemoMode,
                activeColor: Colors.amber,
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            color: const Color(0xFFF8FAFC),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _statusText,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
                FilledButton.icon(
                  onPressed: _isScanning ? _stopScan : _startScan,
                  icon: Icon(_isScanning ? Icons.stop : Icons.bluetooth_searching),
                  label: Text(_isScanning ? 'Dừng quét' : 'Quét BLE'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _isScanning ? Colors.red.shade700 : const Color(0xFF1E3A5F),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _tabIndex == 0 ? _buildSensorTab() : _buildPositionTab(_smoothPos, _currentRoom),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.sensors),
            label: 'Cảm biến (Câu 1)',
          ),
          NavigationDestination(
            icon: Icon(Icons.location_on),
            label: 'Định vị (Câu 2)',
          ),
        ],
      ),
    );
  }

  Widget _buildSensorTab() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: _nodes.values.map((node) {
        final active = node.isActive;
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          elevation: 2,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.bluetooth,
                      color: active ? Colors.green.shade700 : Colors.grey,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Node ${node.nodeId} (${node.name})',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: active ? Colors.green.shade100 : Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        active ? 'LIVE' : 'OFFLINE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: active ? Colors.green.shade800 : Colors.grey.shade700,
                        ),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _metricBox('Nhiệt độ', active ? '${node.tempC.toStringAsFixed(1)} °C' : '--', Colors.red.shade700),
                    _metricBox('Độ ẩm', active ? '${node.humRh.toStringAsFixed(1)} %' : '--', Colors.blue.shade700),
                    _metricBox('Ánh sáng', active ? '${node.lux} lx' : '--', Colors.orange.shade800),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _infoChip('RSSI: ${active ? "${node.rawRssi} dBm" : "--"}'),
                    _infoChip('Kalman: ${active ? "${node.filteredRssi.toStringAsFixed(1)} dBm" : "--"}'),
                    _infoChip('Khoảng cách: ${active ? "${node.distanceM.toStringAsFixed(2)} m" : "--"}'),
                    _infoChip('DHT11: ${active ? (node.dhtOk ? "OK" : "ERR") : "--"}'),
                    _infoChip('BH1750: ${active ? (node.bhOk ? "OK" : "ERR") : "--"}'),
                  ],
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildPositionTab(Offset? pos, int? room) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          color: pos != null ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  pos != null ? Icons.my_location : Icons.hourglass_empty,
                  size: 30,
                  color: pos != null ? Colors.green.shade800 : Colors.orange.shade800,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pos != null ? 'Vị trí hiện tại: PHÒNG $room' : 'Chưa đủ 3 Beacon hoạt động',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pos != null
                            ? 'Tọa độ ước lượng: (${pos.dx.toStringAsFixed(2)} m, ${pos.dy.toStringAsFixed(2)} m)'
                            : 'Cần bật đủ Node 1, 2, 3 (hoặc bật công tắc Demo 3N ở góc phải trên)',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: AspectRatio(
              aspectRatio: 1.0,
              child: CustomPaint(
                painter: IndoorMapPainter(
                  nodes: _nodes.values.toList(),
                  userPos: pos,
                  mapSize: _mapSize,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Kích thước phòng: ${_mapSize.toStringAsFixed(1)} m × ${_mapSize.toStringAsFixed(1)} m',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Slider(
                  value: _mapSize,
                  min: 3.0,
                  max: 8.0,
                  divisions: 10,
                  label: '${_mapSize.toStringAsFixed(1)} m',
                  onChanged: (v) {
                    setState(() {
                      _mapSize = v;
                      _syncAnchorsToMapSize();
                    });
                  },
                ),
                Text(
                  'Hệ số suy hao môi trường n = ${_pathLossN.toStringAsFixed(1)} (Hiệu chỉnh RSSI)',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Slider(
                  value: _pathLossN,
                  min: 1.8,
                  max: 4.0,
                  divisions: 22,
                  label: _pathLossN.toStringAsFixed(1),
                  onChanged: (v) {
                    setState(() {
                      _pathLossN = v;
                      for (final n in _nodes.values) {
                        n.recalcDistance(_pathLossN);
                      }
                    });
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _metricBox(String label, String val, Color color) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
        const SizedBox(height: 4),
        Text(val, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }

  Widget _infoChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Text(text, style: const TextStyle(fontSize: 11.5)),
    );
  }
}

// ============================================================================
// VE BAN DO 4 PHONG & VI TRI NGUOI DUNG (2D)
// ============================================================================
class IndoorMapPainter extends CustomPainter {
  final List<BeaconNode> nodes;
  final Offset? userPos;
  final double mapSize;

  IndoorMapPainter({
    required this.nodes,
    required this.userPos,
    required this.mapSize,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = const Color(0xFFF8FAFC);
    canvas.drawRect(Offset.zero & size, bgPaint);

    final gridPaint = Paint()
      ..color = const Color(0xFFCBD5E1)
      ..strokeWidth = 1;

    final steps = mapSize.round().clamp(3, 8);
    for (int i = 0; i <= steps; i++) {
      final pos = size.width * i / steps;
      canvas.drawLine(Offset(pos, 0), Offset(pos, size.height), gridPaint);
      canvas.drawLine(Offset(0, pos), Offset(size.width, pos), gridPaint);
    }

    final wallPaint = Paint()
      ..color = const Color(0xFF1E3A5F)
      ..strokeWidth = 2.5;
    canvas.drawLine(Offset(size.width / 2, 0), Offset(size.width / 2, size.height), wallPaint);
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), wallPaint);
    canvas.drawRect(Offset.zero & size, wallPaint..style = PaintingStyle.stroke);

    _drawText(canvas, 'Phòng 3', Offset(12, 12), const Color(0xFF64748B));
    _drawText(canvas, 'Phòng 4', Offset(size.width / 2 + 12, 12), const Color(0xFF64748B));
    _drawText(canvas, 'Phòng 1', Offset(12, size.height / 2 + 12), const Color(0xFF64748B));
    _drawText(canvas, 'Phòng 2', Offset(size.width / 2 + 12, size.height / 2 + 12), const Color(0xFF64748B));

    Offset toCanvas(double x, double y) {
      final cx = (x / mapSize) * size.width;
      final cy = size.height - (y / mapSize) * size.height;
      return Offset(cx, cy);
    }

    for (final n in nodes) {
      final c = toCanvas(n.anchorX, n.anchorY);
      if (n.isActive) {
        final radiusPx = (n.distanceM / mapSize) * size.width;
        final circlePaint = Paint()
          ..color = Colors.blue.withOpacity(0.18)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        canvas.drawCircle(c, radiusPx, circlePaint);
      }
      final beaconPaint = Paint()..color = n.isActive ? const Color(0xFF0284C7) : Colors.grey;
      canvas.drawCircle(c, 8, beaconPaint);
      _drawText(
        canvas,
        'N${n.nodeId}',
        c.translate(-8, -20),
        const Color(0xFF0F172A),
        bold: true,
      );
    }

    if (userPos != null) {
      final u = toCanvas(userPos!.dx, userPos!.dy);
      canvas.drawCircle(u, 14, Paint()..color = Colors.red.withOpacity(0.22));
      canvas.drawCircle(u, 7, Paint()..color = Colors.red.shade700);
      _drawText(canvas, 'BẠN', u.translate(-12, 10), Colors.red.shade900, bold: true);
    }
  }

  void _drawText(Canvas canvas, String text, Offset offset, Color color, {bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: bold ? FontWeight.bold : FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant IndoorMapPainter oldDelegate) => true;
}