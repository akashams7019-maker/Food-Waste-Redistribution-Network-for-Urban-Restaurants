import 'dart:async';
import 'dart:convert';
import 'dart:html' as html; // Web CSV download
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'firebase_options.dart';


// Creates a small one-page PDF receipt without requiring an extra package.
Uint8List buildPickupReceiptPdf({
  required String donationId,
  required String foodName,
  required String quantity,
  required String restaurant,
  required String volunteer,
  required String completedAt,
}) {
  String clean(String value) => value
      .replaceAll(RegExp(r'[^\x20-\x7E]'), '?')
      .replaceAll('\\', r'\\')
      .replaceAll('(', r'\(')
      .replaceAll(')', r'\)');

  final lines = <String>[
    'FOOD RESCUE',
    'PICKUP CONFIRMATION RECEIPT',
    '----------------------------------------',
    'Donation ID: $donationId',
    'Food: $foodName',
    'Quantity: $quantity',
    'Restaurant: $restaurant',
    'Volunteer: $volunteer',
    'Completed at: $completedAt',
    'Status: COMPLETED',
    '----------------------------------------',
    'Thank you for helping reduce food waste.',
  ];
  final content = StringBuffer('BT\n/F1 12 Tf\n50 790 Td\n');
  for (var i = 0; i < lines.length; i++) {
    if (i == 0) content.write('/F1 18 Tf\n');
    if (i == 1) content.write('/F1 13 Tf\n');
    if (i == 2) content.write('/F1 10 Tf\n');
    if (i == 3) content.write('/F1 12 Tf\n');
    content.write('(${clean(lines[i])}) Tj\n0 -${i == 0 ? 32 : 25} Td\n');
  }
  content.write('ET');
  final stream = content.toString();
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Length ${ascii.encode(stream).length} >>\nstream\n$stream\nendstream',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(ascii.encode(out.toString()).length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xrefOffset = ascii.encode(out.toString()).length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (var i = 1; i < offsets.length; i++) {
    out.write('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF');
  return Uint8List.fromList(ascii.encode(out.toString()));
}

void downloadPickupReceiptPdf({
  required String donationId,
  required String foodName,
  required String quantity,
  required String restaurant,
  required String volunteer,
  required String completedAt,
}) {
  final bytes = buildPickupReceiptPdf(
    donationId: donationId,
    foodName: foodName,
    quantity: quantity,
    restaurant: restaurant,
    volunteer: volunteer,
    completedAt: completedAt,
  );
  final blob = html.Blob([bytes], 'application/pdf');
  final url = html.Url.createObjectUrlFromBlob(blob);
  final anchor = html.AnchorElement(href: url)
    ..download = 'Food_Rescue_Pickup_Receipt_$donationId.pdf'
    ..click();
  html.Url.revokeObjectUrl(url);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  runApp(const FoodWasteApp());
}

// Firebase Web Push setup. Replace this placeholder with the public Web Push
// certificate key from Firebase Console > Project settings > Cloud Messaging.
const String firebaseWebPushVapidKey = 'BK75Up009AjSwL8agu5mNTeG0goToeUdWR-slrMNXqQitR-fHQf9Yf-oZ-n0eqlQOYe33hGVxap9OA30Z1v_CgQ';

Future<void> registerPushTokenAfterLogin({
  required String accessToken,
}) async {
  try {
    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      debugPrint('Push notifications were not permitted by the user.');
      return;
    }

    if (firebaseWebPushVapidKey == 'PASTE_YOUR_PUBLIC_VAPID_KEY_HERE') {
      debugPrint('Add the Firebase Web Push public VAPID key before enabling push.');
      return;
    }

    final token = await messaging.getToken(vapidKey: firebaseWebPushVapidKey);
    if (token == null || token.isEmpty) {
      debugPrint('Firebase did not return a device token.');
      return;
    }

    final response = await http.post(
      Uri.parse('http://127.0.0.1:8000/users/push-token'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $accessToken',
      },
      body: jsonEncode({'token': token}),
    );

    if (response.statusCode == 200) {
      debugPrint('Food Rescue push token registered.');
    } else {
      debugPrint('Push token registration failed: ${response.statusCode} ${response.body}');
    }
  } catch (error) {
    // Push setup must not prevent a user from signing in.
    debugPrint('Push notification setup error: $error');
  }
}

class MyApp extends FoodWasteApp {
  const MyApp({super.key});
}

class FoodWasteApp extends StatelessWidget {
  const FoodWasteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Food Rescue',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
        ),
        useMaterial3: true,
      ),
      home: const WelcomeScreen(),
    );
  }
}


// WELCOME SCREEN


class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.volunteer_activism,
                  size: 90,
                  color: Colors.green,
                ),

                const SizedBox(height: 25),

                const Text(
                  'Food Rescue',
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),

                const SizedBox(height: 12),

                const Text(
                  'Redistribute surplus food\nand reduce food waste',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 18,
                    color: Colors.black54,
                  ),
                ),

                const SizedBox(height: 45),

                const Text(
                  'Who are you?',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 20),

                // RESTAURANT BUTTON
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) =>
                              const RestaurantLoginScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.restaurant),
                    label: const Text(
                      'Restaurant',
                      style: TextStyle(fontSize: 18),
                    ),
                  ),
                ),

                const SizedBox(height: 15),

                // NGO / VOLUNTEER BUTTON
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) =>
                              const NgoVolunteerAccessScreen(),
                        ),
                      );
                    },
                    icon: const Icon(
                      Icons.volunteer_activism,
                    ),
                    label: const Text(
                      'NGO / Volunteer',
                      style: TextStyle(fontSize: 18),
                    ),
                  ),
                ),

                const SizedBox(height: 15),

                // ADMIN DASHBOARD BUTTON
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const AdminLoginScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.admin_panel_settings),
                    label: const Text(
                      'Admin Dashboard',
                      style: TextStyle(fontSize: 18),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


// ADMIN LOGIN
class AdminLoginScreen extends StatefulWidget {
  const AdminLoginScreen({super.key});

  @override
  State<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends State<AdminLoginScreen> {
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();
  bool isLoading = false;
  bool obscurePassword = true;
  static const String apiUrl = 'http://127.0.0.1:8000';

  @override
  void dispose() {
    usernameController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> login() async {
    final username = usernameController.text.trim();
    final password = passwordController.text;
    if (username.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter admin username and password.')),
      );
      return;
    }

    setState(() => isLoading = true);
    try {
      final response = await http.post(
        Uri.parse('$apiUrl/admin/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username, 'password': password}),
      );

      dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        decoded = <String, dynamic>{};
      }

      if (!mounted) return;
      if (response.statusCode == 200 && decoded is Map &&
          decoded['access_token'] != null) {
        final token = decoded['access_token'].toString();
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => AdminDashboardScreen(adminToken: token),
          ),
        );
      } else {
        final message = decoded is Map
            ? (decoded['detail'] ?? 'Admin login failed.').toString()
            : 'Admin login failed.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not connect to backend. Make sure FastAPI is running.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Admin Login')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.admin_panel_settings,
                    size: 76, color: Colors.green),
                const SizedBox(height: 18),
                const Text('Admin Login',
                    style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
                const SizedBox(height: 26),
                TextField(
                  controller: usernameController,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Admin username',
                    prefixIcon: Icon(Icons.person),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: passwordController,
                  obscureText: obscurePassword,
                  onSubmitted: (_) => isLoading ? null : login(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      onPressed: () => setState(
                          () => obscurePassword = !obscurePassword),
                      icon: Icon(obscurePassword
                          ? Icons.visibility
                          : Icons.visibility_off),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: isLoading ? null : login,
                    child: Text(isLoading ? 'Logging in...' : 'Login'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ADMIN DASHBOARD
class _TrackingLegend extends StatelessWidget {
  final Color color;
  final String label;

  const _TrackingLegend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.location_on, color: color, size: 16),
        const SizedBox(width: 3),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}

class AdminDashboardScreen extends StatefulWidget {
  final String adminToken;
  const AdminDashboardScreen({super.key, required this.adminToken});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';
  final TextEditingController searchController = TextEditingController();

  bool isLoading = true;
  String? errorMessage;
  String selectedFilter = 'All';
  List<dynamic> donations = [];
  int restaurantUsers = 0;
  int ngoUsers = 0;
  int volunteerUsers = 0;
  DateTime? lastUpdated;
  Timer? adminRefreshTimer;
  bool isRefreshing = false;
  Map<String, dynamic>? selectedTrackingDonation;
  List<dynamic> liveVolunteerLocations = [];

  @override
  void initState() {
    super.initState();
    refreshAdminDashboard();
    adminRefreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => refreshAdminDashboard(silent: true),
    );
  }

  @override
  void dispose() {
    adminRefreshTimer?.cancel();
    searchController.dispose();
    super.dispose();
  }

  Future<void> refreshAdminDashboard({bool silent = false}) async {
    if (isRefreshing) return;
    isRefreshing = true;
    await Future.wait([
      loadDonations(silent: silent),
      loadUserSummary(silent: silent),
      loadVolunteerLiveLocations(),
    ]);
    if (mounted) {
      setState(() => lastUpdated = DateTime.now());
    }
    isRefreshing = false;
  }

  Future<void> loadVolunteerLiveLocations() async {
    try {
      final response = await http.get(
        Uri.parse('$apiUrl/admin/live-locations'),
        headers: {'Authorization': 'Bearer ${widget.adminToken}'},
      );
      if (!mounted || response.statusCode != 200) return;
      final decoded = jsonDecode(response.body);
      final items = decoded is List ? decoded : <dynamic>[];
      setState(() => liveVolunteerLocations = items);
    } catch (_) {
      // Keep the last successful volunteer positions if refresh fails.
    }
  }

  Future<void> loadUserSummary({bool silent = false}) async {
    try {
      final response = await http.get(
        Uri.parse('$apiUrl/admin/users'),
        headers: {'Authorization': 'Bearer ${widget.adminToken}'},
      );
      if (!mounted || response.statusCode != 200) return;
      final decoded = jsonDecode(response.body);
      final dynamic rawUsers = decoded is Map ? decoded['users'] : decoded;
      final items = rawUsers is List ? rawUsers : <dynamic>[];
      int restaurants = 0;
      int ngos = 0;
      int volunteers = 0;
      for (final item in items) {
        if (item is! Map) continue;
        final role = (item['role'] ?? '').toString().toLowerCase();
        if (role == 'restaurant') restaurants++;
        if (role == 'ngo') ngos++;
        if (role == 'volunteer') volunteers++;
      }
      setState(() {
        restaurantUsers = restaurants;
        ngoUsers = ngos;
        volunteerUsers = volunteers;
      });
    } catch (_) {
      // Keep the last successful user counts if a silent refresh fails.
    }
  }

  Future<void> loadDonations({bool silent = false}) async {
    if (mounted && !silent) {
      setState(() {
        isLoading = true;
        errorMessage = null;
      });
    }

    try {
      final response = await http.get(Uri.parse('$apiUrl/donations'));
      if (!mounted) return;

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final items = decoded is List ? decoded : <dynamic>[];
        items.sort((a, b) {
          final idA = int.tryParse(
                ((a is Map ? a['id'] : null) ?? '0').toString(),
              ) ??
              0;
          final idB = int.tryParse(
                ((b is Map ? b['id'] : null) ?? '0').toString(),
              ) ??
              0;
          return idB.compareTo(idA);
        });

        setState(() {
          donations = items;
          isLoading = false;
          errorMessage = null;
        });
      } else if (!silent) {
        setState(() {
          isLoading = false;
          errorMessage = 'Server error: HTTP ${response.statusCode}';
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (!silent) {
        setState(() {
          isLoading = false;
          errorMessage =
              'Could not connect to FastAPI. Make sure the backend is running.';
        });
      }
    }
  }

  int countFor(String wantedStatus) {
    return donations.where((item) {
      if (item is! Map) return false;
      return (item['status'] ?? 'Available')
              .toString()
              .toLowerCase() ==
          wantedStatus.toLowerCase();
    }).length;
  }

  List<dynamic> get filteredDonations {
    final query = searchController.text.trim().toLowerCase();
    return donations.where((item) {
      if (item is! Map) return false;
      final status = (item['status'] ?? 'Available').toString();
      final searchableFields = [
        item['food_name'],
        item['id'],
        item['donation_id'],
        item['restaurant_name'],
        item['restaurant'],
        item['food_category'],
        item['category'],
        item['pickup_location'],
        item['location'],
      ];
      final hasAssignedVolunteer =
          (item['volunteer_name'] ?? '').toString().trim().isNotEmpty;
      final matchesFilter = selectedFilter == 'All'
          ? true
          : selectedFilter == 'Unassigned'
              ? !hasAssignedVolunteer &&
                  (status.toLowerCase() == 'available' ||
                      status.toLowerCase() == 'claimed')
              : selectedFilter == 'Assigned'
                  ? hasAssignedVolunteer
                  : status.toLowerCase() == selectedFilter.toLowerCase();
      final matchesSearch = query.isEmpty ||
          searchableFields.any((field) =>
              field != null &&
              field.toString().toLowerCase().contains(query));
      return matchesFilter && matchesSearch;
    }).toList();
  }

  void _showDonationDetails(Map donation) {
    String value(String key, [String fallback = 'Not available']) {
      final raw = donation[key];
      if (raw == null || raw.toString().trim().isEmpty) return fallback;
      return raw.toString();
    }

    final status = value('status', 'Available');
    final normalized = status.toLowerCase();
    final statusColor = normalized == 'completed'
        ? Colors.teal
        : normalized == 'claimed'
            ? Colors.orange
            : normalized == 'expired'
                ? Colors.red
                : Colors.green;

    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(value('food_name', 'Food donation')),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Text('Status: ',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  Chip(
                    label: Text(status),
                    labelStyle: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                    side: BorderSide(color: statusColor),
                  ),
                ],
              ),
              const Divider(),
              const Text(
                'Donation Status Timeline',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              _buildDonationTimeline(donation, status),
              const Divider(),
              _detailLine('Donation ID', value('id', value('donation_id'))),
              _detailLine('Quantity', value('quantity')),
              _detailLine('Description', value('description')),
              _detailLine('Pickup starts', value('pickup_start')),
              _detailLine('Pickup ends', value('pickup_end')),
              _detailLine('Claimed by volunteer', value('volunteer_name')),
              _detailLine('Latitude', value('latitude')),
              _detailLine('Longitude', value('longitude')),
              _detailLine('Created at', value('created_at')),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }


  Widget _buildDonationTimeline(Map donation, String currentStatus) {
    final events = <Map<String, String>>[
      {
        'label': 'Donation posted',
        'time': (donation['created_at'] ?? donation['createdAt'] ?? '').toString(),
      },
      {
        'label': 'Donation claimed',
        'time': (donation['claimed_at'] ?? donation['claim_time'] ?? '').toString(),
      },
      {
        'label': 'Pickup completed',
        'time': (donation['completed_at'] ?? donation['completion_time'] ?? '').toString(),
      },
      {
        'label': 'Donation expired',
        'time': (donation['expired_at'] ?? '').toString(),
      },
    ].where((event) => event['time']!.trim().isNotEmpty).toList();

    if (events.isEmpty) {
      return const Text(
        'No event timestamps are available for this donation yet.',
        style: TextStyle(color: Colors.grey),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < events.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle,
                  size: 17,
                  color: Colors.green.shade700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        events[i]['label']!,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        events[i]['time']!,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Text(
          'Current status: $currentStatus',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _detailLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          SelectableText(value),
        ],
      ),
    );
  }


  List<Marker> get trackingDonationMarkers {
    final markers = <Marker>[];
    for (final item in donations) {
      if (item is! Map) continue;
      final lat = double.tryParse((item['latitude'] ?? '').toString());
      final lng = double.tryParse((item['longitude'] ?? '').toString());
      if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) continue;
      final donation = Map<String, dynamic>.from(item);
      final id = (donation['id'] ?? donation['donation_id'] ?? 'unknown').toString();
      final status = (donation['status'] ?? 'Available').toString().toLowerCase();
      final color = status == 'completed' ? Colors.green : status == 'claimed' ? Colors.orange : status == 'expired' ? Colors.red : Colors.blue;
      markers.add(Marker(point: LatLng(lat, lng), width: 44, height: 50, child: GestureDetector(
        onTap: () { if (mounted) setState(() => selectedTrackingDonation = donation); },
        child: Icon(Icons.location_on, color: color, size: 42),
      )));
    }
    for (final item in liveVolunteerLocations) {
      if (item is! Map) continue;
      final lat = double.tryParse((item['latitude'] ?? '').toString());
      final lng = double.tryParse((item['longitude'] ?? '').toString());
      if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) continue;
      final donationId = (item['donation_id'] ?? 'unknown').toString();
      final volunteerName = (item['volunteer_name'] ?? 'Volunteer').toString();
      markers.add(Marker(point: LatLng(lat, lng), width: 44, height: 50, child: GestureDetector(
        onTap: () { if (!mounted) return; setState(() { selectedTrackingDonation = {
          'food_name': item['food_name'] ?? 'Live volunteer location', 'id': donationId,
          'status': item['status'] ?? 'Claimed', 'volunteer_name': volunteerName,
          'quantity': item['quantity'] ?? 'Not specified', 'description': item['description'] ?? '',
          'pickup_start': item['pickup_start'] ?? '', 'pickup_end': item['pickup_end'] ?? '',
          'latitude': lat, 'longitude': lng, 'updated_at': item['updated_at'],
        }; }); },
        child: const Icon(Icons.person_pin_circle, color: Colors.purple, size: 42),
      )));
    }
    return markers;
  }

  Widget _buildLivePickupTracking() {
    final markers = trackingDonationMarkers;
    final center = markers.isNotEmpty ? markers.first.point : const LatLng(12.9716, 77.5946);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Live Pickup Tracking',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 5),
            Text(
              '${donations.where((item) => item is Map && item['latitude'] != null && item['longitude'] != null).length} saved donation location(s) • ${liveVolunteerLocations.length} active volunteer GPS location(s). Purple markers show volunteers sharing their location.',
              style: TextStyle(color: Colors.grey.shade700),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: const [
                _TrackingLegend(color: Colors.blue, label: 'Available'),
                _TrackingLegend(color: Colors.orange, label: 'Claimed'),
                _TrackingLegend(color: Colors.green, label: 'Completed'),
                _TrackingLegend(color: Colors.red, label: 'Expired'),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 320,
              width: double.infinity,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: FlutterMap(
                  options: MapOptions(initialCenter: center, initialZoom: markers.isEmpty ? 11 : 12),
                  children: [
                    TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.foodrescue.app'),
                    MarkerLayer(markers: markers),
                  ],
                ),
              ),
            ),
            if (selectedTrackingDonation != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (selectedTrackingDonation!['food_name'] ?? 'Food donation').toString(),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 4),
                    Text('Donation ID: ${selectedTrackingDonation!['id'] ?? selectedTrackingDonation!['donation_id'] ?? 'N/A'}'),
                    Text('Status: ${selectedTrackingDonation!['status'] ?? 'Available'}'),
                    Text('Volunteer: ${selectedTrackingDonation!['volunteer_name'] ?? 'Not assigned'}'),
                    Text('Quantity: ${selectedTrackingDonation!['quantity'] ?? 'Not specified'}'),
                    Text('Latitude: ${selectedTrackingDonation!['latitude'] ?? 'Not available'}'),
                    Text('Longitude: ${selectedTrackingDonation!['longitude'] ?? 'Not available'}'),
                    Text('Last location update: ${selectedTrackingDonation!['updated_at'] ?? 'Not available'}'),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('VIEW ASSIGNED DONATION'),
                        onPressed: () {
                          final selectedId = (selectedTrackingDonation!['id'] ??
                                  selectedTrackingDonation!['donation_id'] ?? '')
                              .toString();
                          dynamic assignedDonation;
                          for (final donation in donations) {
                            if (donation is! Map) continue;
                            final donationId = (donation['id'] ??
                                    donation['donation_id'] ?? '')
                                .toString();
                            if (donationId == selectedId) {
                              assignedDonation = donation;
                              break;
                            }
                          }
                          if (assignedDonation != null) {
                            setState(() {
                              selectedTrackingDonation =
                                  Map<String, dynamic>.from(assignedDonation);
                            });
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Assigned donation details are not available yet.'),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'The map refreshes every 10 seconds. Blue, orange, green and red markers show donation status. Purple markers show the latest location of volunteers who have chosen to share GPS. Select a purple marker for volunteer details.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(String title, int count, Color color, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 27),
            const SizedBox(height: 10),
            Text(
              '$count',
              style: TextStyle(
                color: color,
                fontSize: 27,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(title, style: const TextStyle(fontSize: 14)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = donations.length;
    final completed = countFor('Completed');
    final completionRate =
        total == 0 ? 0.0 : (completed / total).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Dashboard'),
        actions: [
          IconButton(
            tooltip: 'Notifications',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const NotificationsScreen(),
                ),
              );
            },
            icon: const Icon(Icons.notifications_outlined),
          ),
          IconButton(
            tooltip: 'Refresh dashboard',
            onPressed: refreshAdminDashboard,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            color: Colors.red, size: 48),
                        const SizedBox(height: 12),
                        Text(errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: refreshAdminDashboard,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try Again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: refreshAdminDashboard,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'System Overview',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text('Monitor donations across Food Rescue.'),
                      const SizedBox(height: 16),
                      GridView.count(
                        crossAxisCount:
                            MediaQuery.of(context).size.width > 1000 ? 4 : 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.15,
                        children: [
                          _statCard('Total Donations', total, Colors.blue,
                              Icons.inventory_2_outlined),
                          _statCard('Available', countFor('Available'),
                              Colors.green, Icons.fastfood),
                          _statCard('Claimed', countFor('Claimed'),
                              Colors.orange, Icons.local_shipping),
                          _statCard('Completed', completed, Colors.teal,
                              Icons.check_circle_outline),
                          _statCard('Expired', countFor('Expired'), Colors.red,
                              Icons.timer_off_outlined),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Registered Users',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      GridView.count(
                        crossAxisCount: MediaQuery.of(context).size.width > 700
                            ? 3
                            : MediaQuery.of(context).size.width > 420
                                ? 2
                                : 1,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.35,
                        children: [
                          _statCard('Restaurants', restaurantUsers, Colors.deepOrange,
                              Icons.restaurant),
                          _statCard('NGOs', ngoUsers, Colors.teal,
                              Icons.volunteer_activism),
                          _statCard('Volunteers', volunteerUsers, Colors.deepPurple,
                              Icons.directions_walk),
                        ],
                      ),
                      Align(
                        alignment: Alignment.center,
                        child: Text(
                          lastUpdated == null
                              ? 'Live refresh every 10 seconds'
                              : 'Updated: ${TimeOfDay.fromDateTime(lastUpdated!).format(context)} • Auto-refresh: 10 sec',
                          textAlign: TextAlign.center,
                          softWrap: true,
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Completion Rate',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${(completionRate * 100).toStringAsFixed(2)}%',
                                style: const TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.teal,
                                ),
                              ),
                              const SizedBox(height: 8),
                              LinearProgressIndicator(value: completionRate),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      _buildLivePickupTracking(),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const ReportsScreen(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.analytics_outlined),
                            label: const Text('Donation Reports'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      const NotificationsScreen(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.notifications_outlined),
                            label: const Text('Notifications'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => ManageUsersScreen(adminToken: widget.adminToken),
                                ),
                              );
                            },
                            icon: const Icon(Icons.people_alt_outlined),
                            label: const Text('Manage Users'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => AdminActivityLogScreen(adminToken: widget.adminToken),
                                ),
                              );
                            },
                            icon: const Icon(Icons.history),
                            label: const Text('Activity Log'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => AdminFeedbackScreen(adminToken: widget.adminToken),
                                ),
                              );
                            },
                            icon: const Icon(Icons.star_rate_outlined),
                            label: const Text('Feedback & Ratings'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => AdminAnalyticsScreen(adminToken: widget.adminToken),
                                ),
                              );
                            },
                            icon: const Icon(Icons.bar_chart),
                            label: const Text('Analytics Dashboard'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Manage Donations',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: searchController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Search by food name or donation ID',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: searchController.text.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: () {
                                    searchController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.clear),
                                ),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: ['All', 'Available', 'Claimed', 'Completed', 'Expired']
                            .map(
                              (filter) => FilterChip(
                                label: Text(filter),
                                selected: selectedFilter == filter,
                                onSelected: (_) =>
                                    setState(() => selectedFilter = filter),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ActionChip(
                            avatar: CircleAvatar(
                              radius: 9,
                              backgroundColor: Colors.indigo,
                              child: Text(
                                '${donations.where((item) {
                                  if (item is! Map) return false;
                                  final raw = (item['created_at'] ??
                                          item['createdAt'] ??
                                          item['created_on'] ??
                                          '')
                                      .toString()
                                      .trim();
                                  final created = DateTime.tryParse(raw);
                                  if (created == null) return false;
                                  final age = DateTime.now().difference(created);
                                  return !age.isNegative &&
                                      age <= const Duration(hours: 24);
                                }).length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            label: const Text('New (24h)'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() => selectedFilter = 'New Donations');
                            },
                          ),
                          ActionChip(
                            avatar: CircleAvatar(
                              radius: 9,
                              backgroundColor: Colors.deepOrange,
                              child: Text(
                                '${donations.where((item) {
                                  if (item is! Map ||
                                      (item['status'] ?? 'Available')
                                              .toString()
                                              .toLowerCase() !=
                                          'available') {
                                    return false;
                                  }
                                  final raw = (item['pickup_end'] ?? '')
                                      .toString()
                                      .trim();
                                  final deadline = DateTime.tryParse(raw);
                                  if (deadline == null) return false;
                                  final remaining =
                                      deadline.difference(DateTime.now());
                                  return !remaining.isNegative &&
                                      remaining <= const Duration(hours: 2);
                                }).length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            label: const Text('Expiring Soon'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() => selectedFilter = 'Expiring Soon');
                            },
                          ),
                          ActionChip(
                            avatar: CircleAvatar(
                              radius: 9,
                              backgroundColor: Colors.cyan,
                              child: Text(
                                '${donations.where((item) {
                                  if (item is! Map) return false;
                                  final status = (item['status'] ?? 'Available')
                                      .toString()
                                      .toLowerCase();
                                  if (status != 'available' && status != 'claimed') {
                                    return false;
                                  }
                                  final now = DateTime.now();
                                  final start = DateTime(now.year, now.month, now.day);
                                  final end = start.add(const Duration(days: 1));
                                  final startAt = DateTime.tryParse(
                                      (item['pickup_start'] ?? '').toString().trim());
                                  final endAt = DateTime.tryParse(
                                      (item['pickup_end'] ?? '').toString().trim());
                                  return [startAt, endAt]
                                      .whereType<DateTime>()
                                      .any((date) =>
                                          !date.isBefore(start) && date.isBefore(end));
                                }).length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            label: const Text('Pickup Today'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() => selectedFilter = 'Pickup Today');
                            },
                          ),
                          ActionChip(
                            avatar: CircleAvatar(
                              radius: 9,
                              backgroundColor: Colors.blueGrey,
                              child: Text(
                                '${donations.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            label: const Text('All'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() => selectedFilter = 'All');
                            },
                          ),
                          ...[
                            ('Available', Colors.green),
                            ('Claimed', Colors.orange),
                            ('Completed', Colors.teal),
                            ('Expired', Colors.red),
                          ].map((entry) {
                          final count = donations.where((item) =>
                              item is Map &&
                              (item['status'] ?? 'Available')
                                  .toString()
                                  .toLowerCase() ==
                              entry.$1.toLowerCase()).length;
                          return ActionChip(
                            avatar: CircleAvatar(
                              radius: 9,
                              backgroundColor: entry.$2,
                              child: Text(
                                '$count',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            label: Text(entry.$1),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() => selectedFilter = entry.$1);
                            },
                          );
                        }).toList(),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'Showing ${filteredDonations.length} of ${donations.length} donations',
                            style: TextStyle(
                              color: Colors.grey.shade700,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (filteredDonations.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: Text('No donations match your search.'),
                          ),
                        )
                      else
                        ...filteredDonations.map((item) {
                          final donation = item is Map
                              ? item
                              : <dynamic, dynamic>{};
                          final name =
                              (donation['food_name'] ?? 'Food donation')
                                  .toString();
                          final id =
                              donation['id'] ?? donation['donation_id'] ?? 'N/A';
                          final quantity =
                              (donation['quantity'] ?? 'Not specified')
                                  .toString();
                          final status =
                              (donation['status'] ?? 'Available').toString();
                          final volunteer =
                              (donation['volunteer_name'] ?? '').toString();
                          final createdRaw = (donation['created_at'] ??
                                  donation['createdAt'] ??
                                  donation['created_on'] ??
                                  '')
                              .toString()
                              .trim();
                          final createdAt = DateTime.tryParse(createdRaw);
                          String postedAgeLabel() {
                            if (createdAt == null) return 'Posted time unavailable';
                            final age = DateTime.now().difference(createdAt);
                            if (age.isNegative) return 'Posted time unavailable';
                            if (age.inMinutes < 1) return 'Posted just now';
                            if (age.inHours < 1) return 'Posted ${age.inMinutes} min ago';
                            if (age.inDays < 1) return 'Posted ${age.inHours} hr ago';
                            if (age.inDays < 30) return 'Posted ${age.inDays} days ago';
                            final months = (age.inDays / 30).floor();
                            return 'Posted $months month${months == 1 ? '' : 's'} ago';
                          }
                          final isNewDonation = createdAt != null &&
                              DateTime.now().difference(createdAt).inHours >= 0 &&
                              DateTime.now().difference(createdAt) <
                                  const Duration(hours: 24);
                          final normalized = status.toLowerCase();
                          final color = normalized == 'completed'
                              ? Colors.teal
                              : normalized == 'claimed'
                                  ? Colors.orange
                                  : normalized == 'expired'
                                      ? Colors.red
                                      : Colors.green;

                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              leading: Icon(Icons.fastfood, color: color),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      name,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                  if (isNewDonation)
                                    Container(
                                      margin: const EdgeInsets.only(left: 8),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.green.shade100,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        'NEW',
                                        style: TextStyle(
                                          color: Colors.green.shade900,
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              subtitle: Text(
                                'Donation ID: $id\n'
                                'Quantity: $quantity\n'
                                '${postedAgeLabel()}\n'
                                'Status: $status'
                                '${volunteer.trim().isEmpty ? '' : '\nClaimed by: $volunteer'}',
                              ),
                              isThreeLine: true,
                              onTap: () => _showDonationDetails(donation),
                              trailing: TextButton.icon(
                                onPressed: () =>
                                    _showDonationDetails(donation),
                                icon: const Icon(Icons.visibility_outlined),
                                label: const Text('View'),
                              ),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
    );
  }
}



// =====================================================
// MANAGE USERS SCREEN
// =====================================================

class ManageUsersScreen extends StatefulWidget {
  final String adminToken;
  const ManageUsersScreen({super.key, required this.adminToken});

  @override
  State<ManageUsersScreen> createState() => _ManageUsersScreenState();
}

class _ManageUsersScreenState extends State<ManageUsersScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';
  final TextEditingController searchController = TextEditingController();

  bool isLoading = true;
  String? errorMessage;
  String selectedRole = 'All';
  String selectedStatus = 'All';
  List<dynamic> users = [];

  @override
  void initState() {
    super.initState();
    loadUsers();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Future<void> updateUserStatus(Map user, String newStatus) async {
    final userId = int.tryParse((user['id'] ?? '').toString());
    if (userId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('User ID is missing.')),
      );
      return;
    }

    final currentStatus = (user['status'] ?? 'Active').toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(newStatus == 'Active' ? 'Activate user?' : 'Deactivate user?'),
        content: Text(
          'Change ${user['full_name'] ?? user['username'] ?? 'this user'} from $currentStatus to $newStatus?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(newStatus),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final response = await http.patch(
        Uri.parse('$apiUrl/admin/users/$userId/status'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.adminToken}',
        },
        body: jsonEncode({'status': newStatus}),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('User ${newStatus.toLowerCase()} successfully.')),
        );
        await loadUsers();
      } else {
        String message = 'Could not update user status (HTTP ${response.statusCode}).';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map && decoded['detail'] != null) {
            message = decoded['detail'].toString();
          }
        } catch (_) {}
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not connect to the backend.')),
      );
    }
  }

  Future<void> loadUsers() async {
    if (!mounted) return;
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final response = await http.get(
        Uri.parse('$apiUrl/admin/users'),
        headers: {'Authorization': 'Bearer ${widget.adminToken}'},
      );
      if (!mounted) return;

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final dynamic rawUsers = decoded is Map ? decoded['users'] : decoded;
        final loadedUsers = rawUsers is List ? rawUsers : <dynamic>[];
        loadedUsers.sort((a, b) {
          final nameA = (a is Map ? (a['full_name'] ?? a['username'] ?? '') : '')
              .toString()
              .toLowerCase();
          final nameB = (b is Map ? (b['full_name'] ?? b['username'] ?? '') : '')
              .toString()
              .toLowerCase();
          return nameA.compareTo(nameB);
        });
        setState(() {
          users = loadedUsers;
          isLoading = false;
        });
      } else {
        setState(() {
          isLoading = false;
          errorMessage = 'Could not load users (HTTP ${response.statusCode}).';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage =
            'Could not connect to FastAPI. Make sure the backend is running.';
      });
    }
  }

  List<dynamic> get filteredUsers {
    final query = searchController.text.trim().toLowerCase();
    return users.where((item) {
      if (item is! Map) return false;
      final name = (item['full_name'] ?? '').toString().toLowerCase();
      final username = (item['username'] ?? '').toString().toLowerCase();
      final email = (item['email'] ?? '').toString().toLowerCase();
      final role = (item['role'] ?? '').toString();
      final status = (item['status'] ?? 'Active').toString();
      final matchesSearch = query.isEmpty ||
          name.contains(query) ||
          username.contains(query) ||
          email.contains(query) ||
          (item['id'] ?? '').toString().contains(query);
      final matchesRole = selectedRole == 'All' ||
          role.toLowerCase() == selectedRole.toLowerCase();
      final matchesStatus = selectedStatus == 'All' ||
          status.toLowerCase() == selectedStatus.toLowerCase();
      return matchesSearch && matchesRole && matchesStatus;
    }).toList();
  }

  int countForRole(String role) => users.where((item) {
        if (item is! Map) return false;
        return (item['role'] ?? '').toString().toLowerCase() == role.toLowerCase();
      }).length;

  void exportUsersToCsv() {
    final rows = <List<String>>[
      ['User ID', 'Full Name', 'Username', 'Email', 'Role', 'Status'],
    ];
    for (final item in filteredUsers) {
      if (item is! Map) continue;
      rows.add([
        (item['id'] ?? '').toString(),
        (item['full_name'] ?? '').toString(),
        (item['username'] ?? '').toString(),
        (item['email'] ?? '').toString(),
        (item['role'] ?? '').toString(),
        (item['status'] ?? 'Active').toString(),
      ]);
    }
    String cell(String value) => '"${value.replaceAll('"', '""')}"';
    final csv = rows.map((row) => row.map(cell).join(',')).join('\r\n');
    final blob = html.Blob([utf8.encode('\uFEFF$csv')], 'text/csv;charset=utf-8;');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: url)
      ..setAttribute('download', 'food_rescue_users.csv')
      ..click();
    html.Url.revokeObjectUrl(url);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Exported ${rows.length - 1} users to CSV.')),
    );
  }

  Widget _summaryCard(String title, int count, Color color, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 25),
            const SizedBox(height: 8),
            Text('$count', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold, color: color)),
            Text(title),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = users.where((item) => item is Map &&
        (item['status'] ?? 'Active').toString().toLowerCase() == 'active').length;
    final inactiveCount = users.where((item) => item is Map &&
        (item['status'] ?? 'Active').toString().toLowerCase() == 'inactive').length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Users'),
        actions: [
          IconButton(
            tooltip: 'Export filtered users to CSV',
            onPressed: users.isEmpty ? null : exportUsersToCsv,
            icon: const Icon(Icons.download),
          ),
          IconButton(
            tooltip: 'Refresh users',
            onPressed: loadUsers,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, color: Colors.red, size: 48),
                        const SizedBox(height: 12),
                        Text(errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: loadUsers,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try Again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: loadUsers,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'User Overview',
                        style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      const Text('View registered restaurants, NGOs, and volunteers.'),
                      const SizedBox(height: 12),
                      GridView.count(
                        crossAxisCount: MediaQuery.of(context).size.width > 700 ? 3 : 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.35,
                        children: [
                          _summaryCard('Total Users', users.length, Colors.blue, Icons.people),
                          _summaryCard('Active', activeCount, Colors.green, Icons.check_circle_outline),
                          _summaryCard('Inactive', inactiveCount, Colors.red, Icons.person_off_outlined),
                          _summaryCard('Restaurants', countForRole('Restaurant'), Colors.orange, Icons.restaurant),
                          _summaryCard('NGOs', countForRole('NGO'), Colors.teal, Icons.volunteer_activism),
                          _summaryCard('Volunteers', countForRole('Volunteer'), Colors.deepPurple, Icons.directions_walk),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: searchController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Search by name, username, email, or ID',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: searchController.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () {
                                    searchController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.clear),
                                ),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text('Filter by role', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: ['All', 'Restaurant', 'NGO', 'Volunteer'].map((role) => ChoiceChip(
                          label: Text(role),
                          selected: selectedRole == role,
                          onSelected: (_) => setState(() => selectedRole = role),
                        )).toList(),
                      ),
                      const SizedBox(height: 8),
                      const Text('Filter by status', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: ['All', 'Active', 'Inactive'].map((status) => ChoiceChip(
                          label: Text(status),
                          selected: selectedStatus == status,
                          onSelected: (_) => setState(() => selectedStatus = status),
                        )).toList(),
                      ),
                      const SizedBox(height: 12),
                      Text('${filteredUsers.length} user(s) shown', style: TextStyle(color: Colors.grey.shade700)),
                      const SizedBox(height: 8),
                      if (filteredUsers.isEmpty)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              children: [
                                Icon(Icons.people_outline, size: 52, color: Colors.grey.shade500),
                                const SizedBox(height: 12),
                                Text(users.isEmpty ? 'No users registered yet.' : 'No users match your search or filters.'),
                                if (users.isEmpty) ...[
                                  const SizedBox(height: 6),
                                  const Text('Users will appear here when they are added to app_users.', textAlign: TextAlign.center),
                                ],
                              ],
                            ),
                          ),
                        )
                      else
                        ...filteredUsers.map((item) {
                          final user = item as Map;
                          final id = (user['id'] ?? 'N/A').toString();
                          final fullName = (user['full_name'] ?? '').toString().trim();
                          final username = (user['username'] ?? '').toString();
                          final email = (user['email'] ?? '').toString();
                          final role = (user['role'] ?? 'Unknown').toString();
                          final status = (user['status'] ?? 'Active').toString();
                          final isActive = status.toLowerCase() == 'active';
                          final roleColor = role.toLowerCase() == 'restaurant'
                              ? Colors.orange
                              : role.toLowerCase() == 'ngo'
                                  ? Colors.teal
                                  : Colors.deepPurple;

                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      CircleAvatar(
                                        backgroundColor: roleColor.withValues(alpha: 0.12),
                                        child: Icon(
                                          role.toLowerCase() == 'restaurant'
                                              ? Icons.restaurant
                                              : role.toLowerCase() == 'ngo'
                                                  ? Icons.volunteer_activism
                                                  : Icons.person,
                                          color: roleColor,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              fullName.isEmpty ? username : fullName,
                                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                                            ),
                                            Text('User ID: $id', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: isActive ? Colors.green.withValues(alpha: 0.12) : Colors.red.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(18),
                                        ),
                                        child: Text(
                                          status,
                                          style: TextStyle(color: isActive ? Colors.green.shade800 : Colors.red.shade800, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  if (username.isNotEmpty) Text('Username: $username'),
                                  if (email.isNotEmpty) ...[
                                    const SizedBox(height: 5),
                                    Text('Email: $email'),
                                  ],
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Chip(
                                      avatar: Icon(Icons.badge_outlined, size: 17, color: roleColor),
                                      label: Text(role),
                                      side: BorderSide(color: roleColor.withValues(alpha: 0.3)),
                                      backgroundColor: roleColor.withValues(alpha: 0.08),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: OutlinedButton.icon(
                                      onPressed: () => updateUserStatus(
                                        user,
                                        isActive ? 'Inactive' : 'Active',
                                      ),
                                      icon: Icon(
                                        isActive ? Icons.person_off_outlined : Icons.check_circle_outline,
                                      ),
                                      label: Text(isActive ? 'Deactivate' : 'Activate'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: isActive ? Colors.red : Colors.green,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
    );
  }
}

// NGO / VOLUNTEER ACCESS: CHOOSE LOGIN OR REGISTRATION
class NgoVolunteerAccessScreen extends StatelessWidget {
  const NgoVolunteerAccessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('NGO / Volunteer Access')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.volunteer_activism, size: 72, color: Colors.green),
              const SizedBox(height: 18),
              const Text(
                'Choose Your Account Type',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.volunteer_activism),
                  label: const Text('NGO Login', style: TextStyle(fontSize: 17)),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const UserLoginScreen(role: 'NGO'),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.person),
                  label: const Text('Volunteer Login', style: TextStyle(fontSize: 17)),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const UserLoginScreen(role: 'Volunteer'),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                'New user? Choose the account type to register.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const UserRegisterScreen(role: 'NGO'),
                    ),
                  );
                },
                child: const Text('NGO Registration'),
              ),
              OutlinedButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const UserRegisterScreen(role: 'Volunteer'),
                    ),
                  );
                },
                child: const Text('Volunteer Registration'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// USER REGISTRATION (RESTAURANT / NGO / VOLUNTEER)
class UserRegisterScreen extends StatefulWidget {
  final String role;
  const UserRegisterScreen({super.key, required this.role});

  @override
  State<UserRegisterScreen> createState() => _UserRegisterScreenState();
}

class _UserRegisterScreenState extends State<UserRegisterScreen> {
  static const String apiUrl = 'http://127.0.0.1:8000';
  final fullNameController = TextEditingController();
  final usernameController = TextEditingController();
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool isSaving = false;

  @override
  void dispose() {
    fullNameController.dispose();
    usernameController.dispose();
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> register() async {
    final fullName = fullNameController.text.trim();
    final username = usernameController.text.trim();
    final email = emailController.text.trim();
    final password = passwordController.text;
    if (fullName.isEmpty || username.isEmpty || email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please complete all fields.')),
      );
      return;
    }
    if (password.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password must be at least 8 characters.')),
      );
      return;
    }
    setState(() => isSaving = true);
    try {
      final response = await http.post(
        Uri.parse('$apiUrl/users/register'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'full_name': fullName,
          'username': username,
          'email': email,
          'password': password,
          'role': widget.role,
        }),
      );
      final data = jsonDecode(response.body);
      if (!mounted) return;
      if (response.statusCode == 201) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Registration successful. You can now log in.')),
        );
        Navigator.pop(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['detail']?.toString() ?? 'Registration failed.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not connect to backend: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.role} Registration')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(children: [
          TextField(controller: fullNameController,
            decoration: const InputDecoration(labelText: 'Full name', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          TextField(controller: usernameController,
            decoration: const InputDecoration(labelText: 'Username', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          TextField(controller: emailController, keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          TextField(controller: passwordController, obscureText: true,
            decoration: const InputDecoration(labelText: 'Password (minimum 8 characters)', border: OutlineInputBorder())),
          const SizedBox(height: 22),
          SizedBox(width: double.infinity, height: 52,
            child: ElevatedButton(onPressed: isSaving ? null : register,
              child: Text(isSaving ? 'Registering...' : 'Register'))),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UserLoginScreen(role: widget.role),
                ),
              );
            },
            child: const Text('Already registered? Login here'),
          ),
        ]),
      ),
    );
  }
}

// NGO / VOLUNTEER LOGIN
class UserLoginScreen extends StatefulWidget {
  final String role;
  const UserLoginScreen({super.key, required this.role});

  @override
  State<UserLoginScreen> createState() => _UserLoginScreenState();
}

class _UserLoginScreenState extends State<UserLoginScreen> {
  static const String apiUrl = 'http://127.0.0.1:8000';
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool isLoading = false;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> login() async {
    final email = emailController.text.trim();
    final password = passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter email and password.')),
      );
      return;
    }

    setState(() => isLoading = true);
    try {
      final response = await http.post(
        Uri.parse('$apiUrl/users/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'password': password}),
      );
      final data = jsonDecode(response.body);
      if (!mounted) return;

      if (response.statusCode == 200) {
        final actualRole = (data['user']?['role'] ?? '').toString().toLowerCase();
        final expectedRole = widget.role.toLowerCase();
        if (actualRole == expectedRole) {
          final accessToken = (data['access_token'] ?? '').toString();
          if (accessToken.isNotEmpty) {
            await registerPushTokenAfterLogin(accessToken: accessToken);
          }
          if (!mounted) return;
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => NgoVolunteerScreen(userRole: widget.role, accessToken: accessToken),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('This account is not registered as ${widget.role}.')),
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['detail']?.toString() ?? 'Login failed.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not connect to backend: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.role} Login')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              widget.role.toLowerCase() == 'ngo'
                  ? Icons.volunteer_activism
                  : Icons.person,
              size: 76,
              color: Colors.green,
            ),
            const SizedBox(height: 22),
            Text(
              '${widget.role} Login',
              style: const TextStyle(fontSize: 27, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 28),
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.email),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Password',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.lock),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton(
                onPressed: isLoading ? null : login,
                child: Text(isLoading ? 'Logging in...' : 'Login'),
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (_) => UserRegisterScreen(role: widget.role),
                  ),
                );
              },
              child: const Text('New user? Register here'),
            ),
          ],
        ),
      ),
    );
  }
}

// RESTAURANT LOGIN


class RestaurantLoginScreen extends StatefulWidget {
  const RestaurantLoginScreen({super.key});

  @override
  State<RestaurantLoginScreen> createState() =>
      _RestaurantLoginScreenState();
}

class _RestaurantLoginScreenState
    extends State<RestaurantLoginScreen> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> login() async {
    if (emailController.text.trim().isEmpty || passwordController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter email and password')),
      );
      return;
    }
    try {
      final response = await http.post(
        Uri.parse('http://127.0.0.1:8000/users/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': emailController.text.trim(),
          'password': passwordController.text,
        }),
      );
      final data = jsonDecode(response.body);
      if (!mounted) return;
      if (response.statusCode == 200 && data['user']['role'].toString().toLowerCase() == 'restaurant') {
        final accessToken = (data['access_token'] ?? '').toString();
        if (accessToken.isNotEmpty) {
          await registerPushTokenAfterLogin(accessToken: accessToken);
        }
        if (!mounted) return;
        Navigator.push(context, MaterialPageRoute(
          builder: (context) => RestaurantDashboard(accessToken: accessToken),
        ));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(data['detail']?.toString() ?? 'This account is not registered as a restaurant.'),
        ));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not connect to backend: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Restaurant Login'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.restaurant,
              size: 80,
              color: Colors.green,
            ),

            const SizedBox(height: 25),

            const Text(
              'Restaurant Login',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 30),

            TextField(
              controller: emailController,
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.email),
              ),
            ),

            const SizedBox(height: 16),

            TextField(
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Password',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.lock),
              ),
            ),

            const SizedBox(height: 25),

            SizedBox(
              width: double.infinity,
              height: 55,
              child: ElevatedButton(
                onPressed: login,
                child: const Text(
                  'Login',
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ),

            const SizedBox(height: 12),
            TextButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const UserRegisterScreen(role: 'Restaurant'),
                  ),
                );
              },
              child: const Text('New restaurant? Register here'),
            ),
          ],
        ),
      ),
    );
  }
}


// RESTAURANT DASHBOARD

class RestaurantDashboard extends StatelessWidget {
  final String accessToken;

  const RestaurantDashboard({super.key, required this.accessToken});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Restaurant Dashboard',
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            const Text(
              'Welcome, Restaurant!',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 10),

            const Text(
              'Manage your surplus food donations.',
              style: TextStyle(fontSize: 16),
            ),

            const SizedBox(height: 30),

            SizedBox(
              width: double.infinity,
              height: 60,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) =>
                          PostFoodScreen(accessToken: accessToken),
                    ),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text(
                  'Post Surplus Food',
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ),

            const SizedBox(height: 15),

            SizedBox(
              width: double.infinity,
              height: 60,
              child: OutlinedButton.icon(
                onPressed: () {
                  debugPrint('My Donations button clicked');
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Opening My Donations...'),
                      duration: Duration(milliseconds: 800),
                    ),
                  );
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (context) => MyDonationsScreen(accessToken: accessToken),
                    ),
                  );
                },
                icon: const Icon(Icons.list),
                label: const Text(
                  'My Donations',
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ),

            const SizedBox(height: 15),

            SizedBox(
              width: double.infinity,
              height: 60,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ReportsScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.analytics_outlined),
                label: const Text(
                  'Donation Reports',
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ),

            const SizedBox(height: 15),

            SizedBox(
              width: double.infinity,
              height: 60,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const NotificationsScreen(),
                    ),
                  );
                },
                icon: const UnreadNotificationIcon(),
                label: const Text(
                  'Notifications',
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


// POST SURPLUS FOOD


class PostFoodScreen extends StatefulWidget {
  final String accessToken;

  const PostFoodScreen({super.key, required this.accessToken});

  @override
  State<PostFoodScreen> createState() =>
      _PostFoodScreenState();
}

class _PostFoodScreenState
    extends State<PostFoodScreen> {
  final foodController =
      TextEditingController();

  final quantityController =
      TextEditingController();

  final descriptionController =
      TextEditingController();

  DateTime? pickupStart;
  DateTime? pickupEnd;

  // Selected restaurant / food pickup location on OpenStreetMap.
  LatLng? selectedLocation;

  bool isLoading = false;

  // FastAPI address
  final String apiUrl =
      'http://127.0.0.1:8000';

  @override
  void dispose() {
    foodController.dispose();
    quantityController.dispose();
    descriptionController.dispose();
    super.dispose();
  }

  Future<void> selectPickupTime(
      bool isStart) async {
    final now = DateTime.now();

    final selectedDate =
        await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate:
          now.add(const Duration(days: 30)),
    );

    if (selectedDate == null) return;
  
    if (!mounted) return;

    final selectedTime =
        await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );

    if (selectedTime == null) return;

    final selectedDateTime = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      selectedTime.hour,
      selectedTime.minute,
    );

    setState(() {
      if (isStart) {
        pickupStart = selectedDateTime;
      } else {
        pickupEnd = selectedDateTime;
      }
    });
  }

  String formatDateTime(
      DateTime? dateTime) {
    if (dateTime == null) {
      return 'Select date and time';
    }

    String twoDigits(int number) {
      return number
          .toString()
          .padLeft(2, '0');
    }

    return '${dateTime.year}-'
        '${twoDigits(dateTime.month)}-'
        '${twoDigits(dateTime.day)} '
        '${twoDigits(dateTime.hour)}:'
        '${twoDigits(dateTime.minute)}:00';
  }

  Future<void> submitDonation() async {
    if (foodController.text.trim().isEmpty ||
        quantityController.text
            .trim()
            .isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter food name and quantity',
          ),
        ),
      );
      return;
    }

    if (selectedLocation == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select the pickup location on the map.'),
        ),
      );
      return;
    }

    if (pickupStart == null ||
        pickupEnd == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(
        const SnackBar(
          content: Text(
            'Please select pickup start and end time',
          ),
        ),
      );
      return;
    }

    // Do not allow pickup times that have already passed.
    final now = DateTime.now();

    if (!pickupStart!.isAfter(now)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pickup start time must be in the future.'),
        ),
      );
      return;
    }

    if (!pickupEnd!.isAfter(pickupStart!)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pickup end time must be after start time.'),
        ),
      );
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      final response = await http.post(
        Uri.parse('$apiUrl/donations'),
        headers: {
          'Content-Type':
              'application/json',
          'Authorization': 'Bearer ${widget.accessToken}',
        },
        body: jsonEncode({
          'food_name':
              foodController.text.trim(),
          'quantity':
              quantityController.text.trim(),
          'description':
              descriptionController.text.trim(),
          'pickup_start':
              formatDateTime(pickupStart),
          'pickup_end':
              formatDateTime(pickupEnd),
          'latitude': selectedLocation!.latitude,
          'longitude': selectedLocation!.longitude,
        }),
      );

      if (!mounted) return;

      if (response.statusCode == 200 ||
          response.statusCode == 201) {
        final data =
            jsonDecode(response.body);

        showDialog(
          context: context,
          builder: (context) {
            return AlertDialog(
              title: const Text(
                'Donation Posted',
              ),
              content: Text(
                'Donation saved successfully!\n\n'
                'Donation ID: '
                '${data['donation_id']}',
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    Navigator.pop(context);
                  },
                  child: const Text('OK'),
                ),
              ],
            );
          },
        );
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(
          SnackBar(
            content: Text(
              'Server error: '
              '${response.statusCode}',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(
        SnackBar(
          content: Text(
            'Could not connect to FastAPI.\n$e',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Post Surplus Food',
        ),
      ),
      body: SingleChildScrollView(
        padding:
            const EdgeInsets.all(20),
        child: Column(
          children: [
            const Icon(
              Icons.fastfood,
              size: 70,
              color: Colors.green,
            ),

            const SizedBox(height: 20),

            TextField(
              controller: foodController,
              decoration:
                  const InputDecoration(
                labelText: 'Food Name',
                hintText:
                    'Example: Vegetable Rice',
                border:
                    OutlineInputBorder(),
                prefixIcon: Icon(
                  Icons.restaurant_menu,
                ),
              ),
            ),

            const SizedBox(height: 16),

            TextField(
              controller:
                  quantityController,
              decoration:
                  const InputDecoration(
                labelText: 'Quantity',
                hintText:
                    'Example: 20 plates',
                border:
                    OutlineInputBorder(),
                prefixIcon: Icon(
                  Icons.inventory,
                ),
              ),
            ),

            const SizedBox(height: 16),

            TextField(
              controller:
                  descriptionController,
              maxLines: 3,
              decoration:
                  const InputDecoration(
                labelText: 'Description',
                hintText:
                    'Enter details about the food',
                border:
                    OutlineInputBorder(),
                prefixIcon: Icon(
                  Icons.description,
                ),
              ),
            ),

            const SizedBox(height: 20),

            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Select Food Pickup Location',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 6),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Tap the map to place a marker at the restaurant pickup point.',
              ),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 280,
                width: double.infinity,
                child: FlutterMap(
                  options: MapOptions(
                    initialCenter: const LatLng(12.9716, 77.5946),
                    initialZoom: 11,
                    onTap: (tapPosition, point) => setState(() => selectedLocation = point),
                  ),
                  children: [
                    TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.foodrescue.app'),
                    if (selectedLocation != null)
                      MarkerLayer(markers: [Marker(
                        point: selectedLocation!, width: 44, height: 50,
                        child: const Icon(Icons.location_on, color: Colors.red, size: 42),
                      )]),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                selectedLocation == null
                    ? 'No location selected yet.'
                    : 'Selected: ${selectedLocation!.latitude.toStringAsFixed(5)}, '
                      '${selectedLocation!.longitude.toStringAsFixed(5)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),

            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              child:
                  OutlinedButton.icon(
                onPressed: () =>
                    selectPickupTime(true),
                icon: const Icon(
                  Icons.access_time,
                ),
                label: Text(
                  pickupStart == null
                      ? 'Select Pickup Start Time'
                      : 'Start: '
                          '${formatDateTime(pickupStart)}',
                ),
              ),
            ),

            const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              child:
                  OutlinedButton.icon(
                onPressed: () =>
                    selectPickupTime(false),
                icon: const Icon(
                  Icons.access_time,
                ),
                label: Text(
                  pickupEnd == null
                      ? 'Select Pickup End Time'
                      : 'End: '
                          '${formatDateTime(pickupEnd)}',
                ),
              ),
            ),

            const SizedBox(height: 25),

            SizedBox(
              width: double.infinity,
              height: 55,
              child:
                  ElevatedButton.icon(
                onPressed:
                    isLoading
                        ? null
                        : submitDonation,
                icon: isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child:
                            CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(
                        Icons.send,
                      ),
                label: Text(
                  isLoading
                      ? 'SAVING...'
                      : 'POST DONATION',
                  style:
                      const TextStyle(
                    fontSize: 18,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =====================================================
// NGO / VOLUNTEER SCREEN
// =====================================================

class _FoodSafetyGuideline extends StatelessWidget {
  final IconData icon;
  final String text;

  const _FoodSafetyGuideline({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: Colors.green.shade800),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

class NgoVolunteerScreen extends StatefulWidget {
  final String userRole;
  final String accessToken;

  const NgoVolunteerScreen({
    super.key,
    required this.userRole,
    required this.accessToken,
  });

  @override
  State<NgoVolunteerScreen> createState() => _NgoVolunteerScreenState();
}

class _NgoVolunteerScreenState
    extends State<NgoVolunteerScreen> {
  final String apiUrl =
      'http://127.0.0.1:8000';

  bool isLoading = true;
  bool _isFetchingDonations = false;
  Timer? liveRefreshTimer;
  final Map<int, StreamSubscription<html.Geoposition>> liveLocationSubscriptions = {};
  final Set<int> activeLocationShares = {};

  List<dynamic> donations = [];
  Map<String, dynamic>? selectedMapDonation;

  // Search and filter controls for the donation list.
  String selectedFilter = 'All';
  String selectedSort = 'Priority';
  String selectedFoodCategory = 'All Food Types';
  final Set<int> savedDonationIds = <int>{};
  final Map<int, String> privateDonationNotes = <int, String>{};
  final Map<int, Set<int>> pickupChecklistState = <int, Set<int>>{};

  static const List<String> pickupChecklistItems = [
    'Confirm the food name and quantity',
    'Check that containers are clean and sealed',
    'Check preparation and pickup times',
    'Confirm safe temperature and transport arrangements',
    'Confirm the pickup with the restaurant',
  ];

  String get _pickupChecklistStorageKey =>
      'food_rescue_pickup_checklist_${widget.userRole.toLowerCase()}';

  void _loadPickupChecklist() {
    try {
      final raw = html.window.localStorage[_pickupChecklistStorageKey];
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        pickupChecklistState.clear();
        decoded.forEach((key, value) {
          final id = int.tryParse(key.toString()) ?? 0;
          if (id > 0 && value is List) {
            pickupChecklistState[id] = value
                .map((item) => int.tryParse(item.toString()))
                .whereType<int>()
                .where((item) => item >= 0 && item < pickupChecklistItems.length)
                .toSet();
          }
        });
      }
    } catch (error) {
      debugPrint('Could not load pickup checklist: $error');
    }
  }

  void _persistPickupChecklist() {
    try {
      html.window.localStorage[_pickupChecklistStorageKey] = jsonEncode(
        pickupChecklistState.map((key, value) => MapEntry(key.toString(), value.toList()..sort())),
      );
    } catch (error) {
      debugPrint('Could not save pickup checklist: $error');
    }
  }

  Future<void> _showPickupChecklist(dynamic donation) async {
    final id = int.tryParse(
          (donation['id'] ?? donation['donation_id'] ?? '0').toString(),
        ) ??
        0;
    if (id == 0) return;
    final checked = Set<int>.from(pickupChecklistState[id] ?? <int>{});
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, dialogSetState) => AlertDialog(
          title: Text('Pickup checklist — Donation #$id'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...List.generate(pickupChecklistItems.length, (index) => CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: checked.contains(index),
                  title: Text(pickupChecklistItems[index]),
                  onChanged: (value) => dialogSetState(() {
                    if (value == true) {
                      checked.add(index);
                    } else {
                      checked.remove(index);
                    }
                  }),
                )),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('${checked.length} of ${pickupChecklistItems.length} completed'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('CLOSE'),
            ),
            FilledButton(
              onPressed: () {
                if (checked.isEmpty) {
                  pickupChecklistState.remove(id);
                } else {
                  pickupChecklistState[id] = Set<int>.from(checked);
                }
                _persistPickupChecklist();
                Navigator.pop(dialogContext);
                if (mounted) setState(() {});
              },
              child: const Text('SAVE CHECKLIST'),
            ),
          ],
        ),
      ),
    );
  }
  final TextEditingController searchController = TextEditingController();

  String get _donationNotesStorageKey =>
      'food_rescue_private_notes_${widget.userRole.toLowerCase()}';

  void _loadPrivateDonationNotes() {
    try {
      final raw = html.window.localStorage[_donationNotesStorageKey];
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        privateDonationNotes
          ..clear()
          ..addAll(decoded.map((key, value) => MapEntry(
                int.tryParse(key.toString()) ?? 0,
                value.toString(),
              )));
        privateDonationNotes.remove(0);
      }
    } catch (error) {
      debugPrint('Could not load private donation notes: $error');
    }
  }

  void _persistPrivateDonationNotes() {
    try {
      html.window.localStorage[_donationNotesStorageKey] =
          jsonEncode(privateDonationNotes.map((key, value) => MapEntry(key.toString(), value)));
    } catch (error) {
      debugPrint('Could not save private donation notes: $error');
    }
  }

  Future<void> _editPrivateDonationNote(dynamic donation) async {
    final id = int.tryParse(
          (donation['id'] ?? donation['donation_id'] ?? '0').toString(),
        ) ??
        0;
    if (id == 0) return;
    final controller = TextEditingController(
      text: privateDonationNotes[id] ?? '',
    );
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Private note for donation #$id'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          maxLength: 300,
          decoration: const InputDecoration(
            hintText: 'Add a reminder for your team...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('SAVE NOTE'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    setState(() {
      if (result.isEmpty) {
        privateDonationNotes.remove(id);
      } else {
        privateDonationNotes[id] = result;
      }
      _persistPrivateDonationNotes();
    });
  }

  String get _savedDonationsStorageKey =>
      'food_rescue_saved_donations_${widget.userRole.toLowerCase()}';

  void _loadSavedDonations() {
    try {
      final raw = html.window.localStorage[_savedDonationsStorageKey];
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        savedDonationIds
          ..clear()
          ..addAll(decoded.map((value) => int.tryParse(value.toString()))
              .whereType<int>());
      }
    } catch (error) {
      debugPrint('Could not load saved donations: $error');
    }
  }

  void _persistSavedDonations() {
    try {
      html.window.localStorage[_savedDonationsStorageKey] =
          jsonEncode(savedDonationIds.toList()..sort());
    } catch (error) {
      debugPrint('Could not save donation bookmarks: $error');
    }
  }

  String _foodCategoryFor(String foodName) {
    final name = foodName.toLowerCase();
    if (RegExp(r'\b(rice|biryani|pulao|roti|chapati|bread|wheat|pasta|noodle|idli|dosa)\b').hasMatch(name)) {
      return 'Rice & Grains';
    }
    if (RegExp(r'\b(vegetable|veggie|spinach|potato|tomato|carrot|beans|salad)\b').hasMatch(name)) {
      return 'Vegetables';
    }
    if (RegExp(r'\b(fruit|apple|banana|orange|mango|grape|papaya)\b').hasMatch(name)) {
      return 'Fruits';
    }
    if (RegExp(r'\b(milk|curd|yogurt|cheese|paneer|butter)\b').hasMatch(name)) {
      return 'Dairy';
    }
    if (RegExp(r'\b(cake|bun|pastry|biscuit|cookie|bakery)\b').hasMatch(name)) {
      return 'Bread & Bakery';
    }
    return 'Other';
  }

  Map<String, int> get foodCategoryCounts {
    final counts = <String, int>{
      'Rice & Grains': 0,
      'Vegetables': 0,
      'Fruits': 0,
      'Dairy': 0,
      'Bread & Bakery': 0,
      'Other': 0,
    };
    for (final donation in donations) {
      final foodName = (donation['food_name'] ?? '').toString();
      final category = _foodCategoryFor(foodName);
      counts[category] = (counts[category] ?? 0) + 1;
    }
    return counts;
  }

  // Newer donations appear first. Donation IDs increase as donations are added.
  List<dynamic> get filteredDonations {
    final query = searchController.text.trim().toLowerCase();

    final results = donations.where((donation) {
      final status = (donation['status'] ?? 'Available')
          .toString()
          .toLowerCase();
      final donationIdForSave = int.tryParse(
            (donation['id'] ?? donation['donation_id'] ?? '0').toString(),
          ) ??
          0;
      bool matchesStatus;
      if (selectedFilter == 'Missing or Invalid Quantity') {
        final rawQuantity = (donation['quantity'] ?? '').toString().trim();
        final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(rawQuantity);
        final quantity = match == null ? null : double.tryParse(match.group(0)!);
        matchesStatus = quantity == null || quantity <= 0;
      } else if (selectedFilter == 'Medium Quantity (6-19)') {
        final rawQuantity = (donation['quantity'] ?? '').toString();
        final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(rawQuantity);
        final quantity = match == null ? null : double.tryParse(match.group(0)!);
        matchesStatus = quantity != null && quantity >= 6 && quantity < 20;
      } else if (selectedFilter == 'Small Quantity (1-5)') {
        final rawQuantity = (donation['quantity'] ?? '').toString();
        final match = RegExp(r'-?\\d+(?:\\.\\d+)?').firstMatch(rawQuantity);
        final quantity = match == null ? null : double.tryParse(match.group(0)!);
        matchesStatus = quantity != null && quantity >= 1 && quantity <= 5;
      } else if (selectedFilter == 'Bulk Quantity (20+)') {
        final rawQuantity = (donation['quantity'] ?? '').toString();
        final match = RegExp(r'-?\\d+(?:\\.\\d+)?').firstMatch(rawQuantity);
        final quantity = match == null ? null : double.tryParse(match.group(0)!);
        matchesStatus = quantity != null && quantity >= 20;
      } else if (selectedFilter == 'Saved') {
        matchesStatus = savedDonationIds.contains(donationIdForSave);
      } else if (selectedFilter == 'With Notes') {
        matchesStatus = (privateDonationNotes[donationIdForSave] ?? '').trim().isNotEmpty;
      } else if (selectedFilter == 'Checklist Pending') {
        final checkedCount = pickupChecklistState[donationIdForSave]?.length ?? 0;
        matchesStatus = checkedCount < pickupChecklistItems.length;
      } else if (selectedFilter == 'Checklist Complete') {
        final checkedCount = pickupChecklistState[donationIdForSave]?.length ?? 0;
        matchesStatus = checkedCount >= pickupChecklistItems.length;
      } else if (selectedFilter == 'Claim History') {
        matchesStatus = status == 'claimed' || status == 'completed';
      } else if (selectedFilter == 'Claimed Without Volunteer') {
        final volunteerName = (donation['volunteer_name'] ?? '').toString().trim();
        matchesStatus = status == 'claimed' && volunteerName.isEmpty;
      } else if (selectedFilter == 'With Volunteer Assigned') {
        final volunteerName = (donation['volunteer_name'] ?? '').toString().trim();
        matchesStatus =
            (status == 'claimed' || status == 'completed') &&
            volunteerName.isNotEmpty;
      } else if (selectedFilter == 'Claimed Today') {
        final rawClaimTime =
            (donation['claimed_at'] ?? donation['claim_time'] ?? '').toString().trim();
        final claimTime = DateTime.tryParse(rawClaimTime);
        final now = DateTime.now();
        final todayStart = DateTime(now.year, now.month, now.day);
        final tomorrow = todayStart.add(const Duration(days: 1));
        matchesStatus = (status == 'claimed' || status == 'completed') &&
            claimTime != null &&
            !claimTime.isBefore(todayStart) &&
            claimTime.isBefore(tomorrow);
      } else if (selectedFilter == 'Claimed This Week') {
        final rawClaimTime =
            (donation['claimed_at'] ?? donation['claim_time'] ?? '')
                .toString()
                .trim();
        final claimTime = DateTime.tryParse(rawClaimTime);
        final now = DateTime.now();
        final weekStart = DateTime(now.year, now.month, now.day)
            .subtract(Duration(days: now.weekday - 1));
        final nextWeekStart = weekStart.add(const Duration(days: 7));
        matchesStatus = (status == 'claimed' || status == 'completed') &&
            claimTime != null &&
            !claimTime.isBefore(weekStart) &&
            claimTime.isBefore(nextWeekStart);
      } else if (selectedFilter == 'Completed Today') {
        final rawCompletionTime =
            (donation['completed_at'] ?? donation['completion_time'] ?? '').toString().trim();
        final completionTime = DateTime.tryParse(rawCompletionTime);
        final now = DateTime.now();
        final todayStart = DateTime(now.year, now.month, now.day);
        final tomorrow = todayStart.add(const Duration(days: 1));
        matchesStatus = status == 'completed' &&
            completionTime != null &&
            !completionTime.isBefore(todayStart) &&
            completionTime.isBefore(tomorrow);
      } else if (selectedFilter == 'Completed This Week') {
        final rawCompletionTime =
            (donation['completed_at'] ?? donation['completion_time'] ?? '')
                .toString()
                .trim();
        final completionTime = DateTime.tryParse(rawCompletionTime);
        final now = DateTime.now();
        final weekStart = DateTime(now.year, now.month, now.day)
            .subtract(Duration(days: now.weekday - 1));
        final nextWeekStart = weekStart.add(const Duration(days: 7));
        matchesStatus = status == 'completed' &&
            completionTime != null &&
            !completionTime.isBefore(weekStart) &&
            completionTime.isBefore(nextWeekStart);
      } else if (selectedFilter == 'Overdue Pickup') {
        final rawDeadline = (donation['pickup_end'] ?? '').toString().trim();
        final deadline = DateTime.tryParse(rawDeadline);
        matchesStatus = (status == 'available' || status == 'claimed') &&
            deadline != null &&
            deadline.isBefore(DateTime.now());
      } else if (selectedFilter == 'Missing Pickup Details') {
        final pickupLocation = (donation['pickup_location'] ??
                donation['location'] ??
                donation['address'] ??
                '').toString().trim();
        final pickupStart = (donation['pickup_start'] ?? '').toString().trim();
        final pickupEnd = (donation['pickup_end'] ?? '').toString().trim();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            (pickupLocation.isEmpty ||
                pickupStart.isEmpty ||
                pickupEnd.isEmpty);
      } else if (selectedFilter == 'Incomplete Donation Details') {
        final foodName = (donation['food_name'] ?? '').toString().trim();
        final quantity = (donation['quantity'] ?? '').toString().trim();
        final pickupLocation = (donation['pickup_location'] ??
                donation['location'] ??
                donation['address'] ??
                '').toString().trim();
        final pickupStart = (donation['pickup_start'] ?? '').toString().trim();
        final pickupEnd = (donation['pickup_end'] ?? '').toString().trim();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            (foodName.isEmpty ||
                quantity.isEmpty ||
                pickupLocation.isEmpty ||
                pickupStart.isEmpty ||
                pickupEnd.isEmpty);
      } else if (selectedFilter == 'Complete Donation Details') {
        final foodName = (donation['food_name'] ?? '').toString().trim();
        final quantity = (donation['quantity'] ?? '').toString().trim();
        final pickupLocation = (donation['pickup_location'] ??
                donation['location'] ??
                donation['address'] ??
                '').toString().trim();
        final pickupStart = (donation['pickup_start'] ?? '').toString().trim();
        final pickupEnd = (donation['pickup_end'] ?? '').toString().trim();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            foodName.isNotEmpty &&
            quantity.isNotEmpty &&
            pickupLocation.isNotEmpty &&
            pickupStart.isNotEmpty &&
            pickupEnd.isNotEmpty;
      } else if (selectedFilter == 'With Food Description') {
        final description = (donation['description'] ??
                donation['food_description'] ??
                donation['notes'] ??
                '')
            .toString()
            .trim();
        matchesStatus = description.isNotEmpty;
      } else if (selectedFilter == 'Missing Food Description') {
        final description = (donation['description'] ??
                donation['food_description'] ??
                donation['notes'] ??
                '')
            .toString()
            .trim();
        matchesStatus = description.isEmpty &&
            (status == 'available' || status == 'claimed');
      } else if (selectedFilter == 'Starting Soon') {
        final rawStart = (donation['pickup_start'] ?? '').toString().trim();
        final pickupStart = DateTime.tryParse(rawStart);
        final remaining = pickupStart?.difference(DateTime.now());
        matchesStatus = (status == 'available' || status == 'claimed') &&
            remaining != null &&
            !remaining.isNegative &&
            remaining <= const Duration(hours: 1);
      } else if (selectedFilter == 'Pickup Starting in 2-4 Hours') {
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final remaining = pickupStart?.difference(DateTime.now());
        matchesStatus = (status == 'available' || status == 'claimed') &&
            remaining != null &&
            remaining >= const Duration(hours: 2) &&
            remaining <= const Duration(hours: 4);
      } else if (selectedFilter == 'Pickup Starting in 4-8 Hours') {
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final remaining = pickupStart?.difference(DateTime.now());
        matchesStatus = (status == 'available' || status == 'claimed') &&
            remaining != null &&
            remaining > const Duration(hours: 4) &&
            remaining <= const Duration(hours: 8);
      } else if (selectedFilter == 'Pickup Window Active') {
        final now = DateTime.now();
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        );
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupStart != null &&
            pickupEnd != null &&
            !now.isBefore(pickupStart) &&
            !now.isAfter(pickupEnd);
      } else if (selectedFilter == 'Pickup Ending in Next 24 Hours') {
        final now = DateTime.now();
        final nextDay = now.add(const Duration(hours: 24));
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        )?.toLocal();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupEnd != null &&
            !pickupEnd.isBefore(now) &&
            !pickupEnd.isAfter(nextDay);
      } else if (selectedFilter == 'Pickup Ending This Week') {
        final now = DateTime.now();
        final endOfWeek = DateTime(
          now.year,
          now.month,
          now.day,
        ).add(Duration(days: DateTime.sunday - now.weekday + 1))
            .subtract(const Duration(milliseconds: 1));
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        )?.toLocal();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupEnd != null &&
            !pickupEnd.isBefore(now) &&
            !pickupEnd.isAfter(endOfWeek);
      } else if (selectedFilter == 'Pickup Ending Tomorrow') {
        final now = DateTime.now();
        final tomorrow = DateTime(now.year, now.month, now.day)
            .add(const Duration(days: 1));
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        )?.toLocal();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupEnd != null &&
            pickupEnd.isAfter(now) &&
            pickupEnd.year == tomorrow.year &&
            pickupEnd.month == tomorrow.month &&
            pickupEnd.day == tomorrow.day;
      } else if (selectedFilter == 'Pickup Ending Today') {
        final now = DateTime.now();
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        )?.toLocal();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupEnd != null &&
            pickupEnd.isAfter(now) &&
            pickupEnd.year == now.year &&
            pickupEnd.month == now.month &&
            pickupEnd.day == now.day;
      } else if (selectedFilter == 'Pickup Ending in 2-6 Hours') {
        final now = DateTime.now();
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        );
        final timeRemaining = pickupEnd?.difference(now);
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupStart != null &&
            pickupEnd != null &&
            !now.isBefore(pickupStart) &&
            timeRemaining != null &&
            timeRemaining > const Duration(hours: 2) &&
            timeRemaining <= const Duration(hours: 6);
      } else if (selectedFilter == 'Pickup Ending Soon') {
        final now = DateTime.now();
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        );
        final timeRemaining = pickupEnd?.difference(now);
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupStart != null &&
            pickupEnd != null &&
            !now.isBefore(pickupStart) &&
            timeRemaining != null &&
            !timeRemaining.isNegative &&
            timeRemaining <= const Duration(hours: 2);
      } else if (selectedFilter == 'Needs Attention') {
        final pickupLocation = (donation['pickup_location'] ??
                donation['location'] ??
                donation['address'] ??
                '').toString().trim();
        final pickupStartRaw = (donation['pickup_start'] ?? '').toString().trim();
        final pickupEndRaw = (donation['pickup_end'] ?? '').toString().trim();
        final deadline = DateTime.tryParse(pickupEndRaw);
        final activeStatus = status == 'available' || status == 'claimed';
        final missingDetails = pickupLocation.isEmpty ||
            pickupStartRaw.isEmpty ||
            pickupEndRaw.isEmpty;
        final overdue = deadline != null && deadline.isBefore(DateTime.now());
        matchesStatus = activeStatus && (missingDetails || overdue);
      } else if (selectedFilter == 'All') {
        matchesStatus = true;
      } else if (selectedFilter == 'Expiring Soon') {
        final rawDeadline = (donation['pickup_end'] ?? '').toString().trim();
        final deadline = DateTime.tryParse(rawDeadline);
        final remaining = deadline?.difference(DateTime.now());
        matchesStatus = status == 'available' &&
            remaining != null &&
            !remaining.isNegative &&
            remaining <= const Duration(hours: 2);
      } else if (selectedFilter == 'Pickup Today') {
        final now = DateTime.now();
        final start = DateTime(now.year, now.month, now.day);
        final end = start.add(const Duration(days: 1));
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        );
        final pickupDates = [pickupStart, pickupEnd].whereType<DateTime>();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupDates.any((date) => !date.isBefore(start) && date.isBefore(end));
      } else if (selectedFilter == 'Pickup Tomorrow') {
        final now = DateTime.now();
        final tomorrowStart = DateTime(now.year, now.month, now.day)
            .add(const Duration(days: 1));
        final dayAfterTomorrow = tomorrowStart.add(const Duration(days: 1));
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        );
        final pickupDates = [pickupStart, pickupEnd].whereType<DateTime>();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupDates.any((date) =>
                !date.isBefore(tomorrowStart) && date.isBefore(dayAfterTomorrow));
      } else if (selectedFilter == 'Pickup This Week') {
        final now = DateTime.now();
        final weekStart = DateTime(now.year, now.month, now.day);
        final weekEnd = weekStart.add(const Duration(days: 7));
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        );
        final pickupDates = [pickupStart, pickupEnd].whereType<DateTime>();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupDates.any((date) =>
                !date.isBefore(weekStart) && date.isBefore(weekEnd));
      } else if (selectedFilter == 'Pickup Next 24 Hours') {
        final now = DateTime.now();
        final nextDay = now.add(const Duration(hours: 24));
        final pickupStart = DateTime.tryParse(
          (donation['pickup_start'] ?? '').toString().trim(),
        );
        final pickupEnd = DateTime.tryParse(
          (donation['pickup_end'] ?? '').toString().trim(),
        );
        final pickupDates = [pickupStart, pickupEnd].whereType<DateTime>();
        matchesStatus = (status == 'available' || status == 'claimed') &&
            pickupDates.any((date) =>
                !date.isBefore(now) && !date.isAfter(nextDay));
      } else if (selectedFilter == 'Posted Last 30 Days') {
        final createdRaw = (donation['created_at'] ??
                donation['createdAt'] ??
                donation['created_on'] ??
                '')
            .toString()
            .trim();
        final createdAt = DateTime.tryParse(createdRaw)?.toLocal();
        final now = DateTime.now();
        final thirtyDaysAgo = now.subtract(const Duration(days: 30));
        matchesStatus = createdAt != null &&
            !createdAt.isBefore(thirtyDaysAgo) &&
            !createdAt.isAfter(now);
      } else if (selectedFilter == 'Posted Last 7 Days') {
        final createdRaw = (donation['created_at'] ??
                donation['createdAt'] ??
                donation['created_on'] ??
                '')
            .toString()
            .trim();
        final createdAt = DateTime.tryParse(createdRaw)?.toLocal();
        final now = DateTime.now();
        final sevenDaysAgo = now.subtract(const Duration(days: 7));
        matchesStatus = createdAt != null &&
            !createdAt.isBefore(sevenDaysAgo) &&
            !createdAt.isAfter(now);
      } else if (selectedFilter == 'Posted This Month') {
        final createdRaw = (donation['created_at'] ??
                donation['createdAt'] ??
                donation['created_on'] ??
                '')
            .toString()
            .trim();
        final createdAt = DateTime.tryParse(createdRaw)?.toLocal();
        final now = DateTime.now();
        final startOfMonth = DateTime(now.year, now.month, 1);
        matchesStatus = createdAt != null &&
            !createdAt.isBefore(startOfMonth) &&
            !createdAt.isAfter(now);
      } else if (selectedFilter == 'Posted This Week') {
        final createdRaw = (donation['created_at'] ??
                donation['createdAt'] ??
                donation['created_on'] ??
                '')
            .toString()
            .trim();
        final createdAt = DateTime.tryParse(createdRaw)?.toLocal();
        final now = DateTime.now();
        final startOfWeek = DateTime(now.year, now.month, now.day)
            .subtract(Duration(days: now.weekday - DateTime.monday));
        matchesStatus = createdAt != null &&
            !createdAt.isBefore(startOfWeek) &&
            !createdAt.isAfter(now);
      } else if (selectedFilter == 'Posted Yesterday') {
        final createdRaw = (donation['created_at'] ??
                donation['createdAt'] ??
                donation['created_on'] ??
                '')
            .toString()
            .trim();
        final createdAt = DateTime.tryParse(createdRaw)?.toLocal();
        final yesterday = DateTime.now();
        final targetDay = DateTime(yesterday.year, yesterday.month, yesterday.day)
            .subtract(const Duration(days: 1));
        matchesStatus = createdAt != null &&
            createdAt.year == targetDay.year &&
            createdAt.month == targetDay.month &&
            createdAt.day == targetDay.day;
      } else if (selectedFilter == 'Posted Today') {
        final createdRaw = (donation['created_at'] ??
                donation['createdAt'] ??
                donation['created_on'] ??
                '')
            .toString()
            .trim();
        final createdAt = DateTime.tryParse(createdRaw)?.toLocal();
        final now = DateTime.now();
        matchesStatus = createdAt != null &&
            createdAt.year == now.year &&
            createdAt.month == now.month &&
            createdAt.day == now.day;
      } else if (selectedFilter == 'New Donations') {
        final createdRaw = (donation['created_at'] ??
                donation['createdAt'] ??
                donation['created_on'] ??
                '')
            .toString()
            .trim();
        final createdAt = DateTime.tryParse(createdRaw);
        final age = createdAt == null
            ? null
            : DateTime.now().difference(createdAt);
        matchesStatus = age != null &&
            !age.isNegative &&
            age <= const Duration(hours: 24);
      } else {
        matchesStatus = status == selectedFilter.toLowerCase();
      }

      final foodName = (donation['food_name'] ?? '').toString().toLowerCase();
      final donationId =
          (donation['id'] ?? donation['donation_id'] ?? '').toString();
      final restaurantName = (donation['restaurant_name'] ??
              donation['restaurant'] ??
              donation['donor_name'] ??
              '').toString().toLowerCase();
      final location = (donation['location'] ??
              donation['address'] ??
              donation['pickup_location'] ??
              '').toString().toLowerCase();
      final volunteerName = (donation['volunteer_name'] ?? '')
          .toString()
          .toLowerCase();
      final privateNote = (privateDonationNotes[donationIdForSave] ?? '')
          .toLowerCase();
      final description = (donation['description'] ??
              donation['food_description'] ??
              donation['notes'] ??
              '')
          .toString()
          .toLowerCase();
      final matchesSearch = query.isEmpty ||
          foodName.contains(query) ||
          donationId.contains(query) ||
          restaurantName.contains(query) ||
          location.contains(query) ||
          volunteerName.contains(query) ||
          description.contains(query) ||
          privateNote.contains(query);

      final category = _foodCategoryFor(foodName);
      final matchesCategory = selectedFoodCategory == 'All Food Types' ||
          category == selectedFoodCategory;

      return matchesStatus && matchesSearch && matchesCategory;
    }).toList();

    // Smart priority: available donations first, ordered by nearest
    // pickup deadline. Other statuses follow in a predictable order.
    int statusPriority(dynamic donation) {
      final status = (donation['status'] ?? 'Available')
          .toString()
          .toLowerCase();
      switch (status) {
        case 'available':
          return 0;
        case 'claimed':
          return 1;
        case 'completed':
          return 2;
        case 'expired':
          return 3;
        default:
          return 4;
      }
    }

    DateTime deadline(dynamic donation) {
      final raw = (donation['pickup_end'] ?? '').toString().trim();
      return DateTime.tryParse(raw) ?? DateTime(9999);
    }

    DateTime pickupStartTime(dynamic donation) {
      final raw = (donation['pickup_start'] ?? '').toString().trim();
      return DateTime.tryParse(raw) ?? DateTime(9999);
    }

    DateTime eventTime(dynamic donation, List<String> keys) {
      for (final key in keys) {
        final raw = (donation[key] ?? '').toString().trim();
        final parsed = DateTime.tryParse(raw);
        if (parsed != null) return parsed;
      }
      return DateTime(1);
    }

    int donationId(dynamic donation) => int.tryParse(
          (donation['id'] ?? donation['donation_id'] ?? '0').toString(),
        ) ?? 0;

    double quantityValue(dynamic donation) {
      final raw = (donation['quantity'] ?? '').toString();
      final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(raw);
      return match == null ? 0 : (double.tryParse(match.group(0)!) ?? 0);
    }

    int detailsCompleteness(dynamic donation) {
      final values = [
        donation['food_name'],
        donation['quantity'],
        donation['pickup_location'] ??
            donation['location'] ??
            donation['address'],
        donation['pickup_start'],
        donation['pickup_end'],
      ];
      return values.where((value) =>
          value != null && value.toString().trim().isNotEmpty).length;
    }

    results.sort((a, b) {
      if (selectedSort == 'Earliest Pickup Start' ||
          selectedSort == 'Latest Pickup Start') {
        final startA = pickupStartTime(a);
        final startB = pickupStartTime(b);
        final missingA = startA.year >= 9999;
        final missingB = startB.year >= 9999;
        if (missingA != missingB) return missingA ? 1 : -1;
        final startCompare = startA.compareTo(startB);
        if (startCompare != 0) {
          return selectedSort == 'Earliest Pickup Start'
              ? startCompare
              : -startCompare;
        }
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Most Complete Details' ||
          selectedSort == 'Least Complete Details') {
        final completenessCompare =
            detailsCompleteness(a).compareTo(detailsCompleteness(b));
        if (completenessCompare != 0) {
          return selectedSort == 'Most Complete Details'
              ? -completenessCompare
              : completenessCompare;
        }
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Recently Claimed') {
        final timeCompare = eventTime(
          b, ['claimed_at', 'claim_time'],
        ).compareTo(eventTime(a, ['claimed_at', 'claim_time']));
        if (timeCompare != 0) return timeCompare;
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Recently Completed') {
        final timeCompare = eventTime(
          b, ['completed_at', 'completion_time'],
        ).compareTo(eventTime(a, ['completed_at', 'completion_time']));
        if (timeCompare != 0) return timeCompare;
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Newest') return donationId(b).compareTo(donationId(a));
      if (selectedSort == 'Oldest') return donationId(a).compareTo(donationId(b));
      if (selectedSort == 'Largest Quantity') {
        final quantityCompare = quantityValue(b).compareTo(quantityValue(a));
        if (quantityCompare != 0) return quantityCompare;
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Smallest Quantity') {
        final quantityCompare = quantityValue(a).compareTo(quantityValue(b));
        if (quantityCompare != 0) return quantityCompare;
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Food Name A-Z' ||
          selectedSort == 'Food Name Z-A') {
        final nameA = (a['food_name'] ?? '').toString().toLowerCase();
        final nameB = (b['food_name'] ?? '').toString().toLowerCase();
        final nameCompare = nameA.compareTo(nameB);
        if (nameCompare != 0) {
          return selectedSort == 'Food Name A-Z'
              ? nameCompare
              : -nameCompare;
        }
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Restaurant A-Z' ||
          selectedSort == 'Restaurant Z-A') {
        final restaurantA = (a['restaurant_name'] ??
                a['restaurant'] ??
                a['donor_name'] ??
                '')
            .toString()
            .toLowerCase();
        final restaurantB = (b['restaurant_name'] ??
                b['restaurant'] ??
                b['donor_name'] ??
                '')
            .toString()
            .toLowerCase();
        final restaurantCompare = restaurantA.compareTo(restaurantB);
        if (restaurantCompare != 0) {
          return selectedSort == 'Restaurant A-Z'
              ? restaurantCompare
              : -restaurantCompare;
        }
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Pickup Location A-Z' ||
          selectedSort == 'Pickup Location Z-A') {
        final locationA = (a['pickup_location'] ??
                a['location'] ??
                a['address'] ??
                '')
            .toString()
            .trim()
            .toLowerCase();
        final locationB = (b['pickup_location'] ??
                b['location'] ??
                b['address'] ??
                '')
            .toString()
            .trim()
            .toLowerCase();
        if (locationA.isEmpty != locationB.isEmpty) {
          return locationA.isEmpty ? 1 : -1;
        }
        final locationCompare = locationA.compareTo(locationB);
        if (locationCompare != 0) {
          return selectedSort == 'Pickup Location A-Z'
              ? locationCompare
              : -locationCompare;
        }
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Volunteer A-Z' ||
          selectedSort == 'Volunteer Z-A') {
        final volunteerA = (a['volunteer_name'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final volunteerB = (b['volunteer_name'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        if (volunteerA.isEmpty != volunteerB.isEmpty) {
          return volunteerA.isEmpty ? 1 : -1;
        }
        final volunteerCompare = volunteerA.compareTo(volunteerB);
        if (volunteerCompare != 0) {
          return selectedSort == 'Volunteer A-Z'
              ? volunteerCompare
              : -volunteerCompare;
        }
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Food Category A-Z' ||
          selectedSort == 'Food Category Z-A') {
        final foodA = (a['food_name'] ?? a['food'] ?? '').toString();
        final foodB = (b['food_name'] ?? b['food'] ?? '').toString();
        final categoryA = _foodCategoryFor(foodA);
        final categoryB = _foodCategoryFor(foodB);
        final categoryCompare = categoryA.compareTo(categoryB);
        if (categoryCompare != 0) {
          return selectedSort == 'Food Category A-Z'
              ? categoryCompare
              : -categoryCompare;
        }
        final nameCompare = foodA.toLowerCase().compareTo(foodB.toLowerCase());
        if (nameCompare != 0) return nameCompare;
        return donationId(b).compareTo(donationId(a));
      }
      if (selectedSort == 'Earliest Pickup Deadline' ||
          selectedSort == 'Latest Pickup Deadline') {
        final dateA = deadline(a);
        final dateB = deadline(b);
        final missingA = dateA.year >= 9999;
        final missingB = dateB.year >= 9999;
        if (missingA != missingB) return missingA ? 1 : -1;
        final dateCompare = dateA.compareTo(dateB);
        if (dateCompare != 0) {
          return selectedSort == 'Earliest Pickup Deadline'
              ? dateCompare
              : -dateCompare;
        }
        return donationId(b).compareTo(donationId(a));
      }

      // Priority: available first, then nearest pickup deadline.
      final priorityCompare = statusPriority(a).compareTo(statusPriority(b));
      if (priorityCompare != 0) return priorityCompare;
      if (statusPriority(a) == 0) {
        final deadlineCompare = deadline(a).compareTo(deadline(b));
        if (deadlineCompare != 0) return deadlineCompare;
      }
      return donationId(b).compareTo(donationId(a));
    });

    return results;
  }

  @override
  void initState() {
    super.initState();
    _loadSavedDonations();
    _loadPrivateDonationNotes();
    _loadPickupChecklist();
    loadDonations();

    // Keep donation status and pickup progress in sync across users.
    liveRefreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => loadDonations(showLoading: false, silent: true),
    );
  }

  @override
  void dispose() {
    liveRefreshTimer?.cancel();
    for (final subscription in liveLocationSubscriptions.values) {
      subscription.cancel();
    }
    liveLocationSubscriptions.clear();
    searchController.dispose();
    super.dispose();
  }

  // Get the latest donation status from FastAPI.
  Future<void> loadDonations({
    bool showLoading = false,
    bool silent = false,
  }) async {
    if (_isFetchingDonations) return;
    _isFetchingDonations = true;

    if (showLoading && mounted) {
      setState(() => isLoading = true);
    }

    try {
      final response = await http.get(
        Uri.parse('$apiUrl/donations'),
      );

      if (!mounted) return;

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List) {
          setState(() {
            donations = decoded;
            isLoading = false;
          });
        } else {
          setState(() => isLoading = false);
        }
      } else {
        setState(() => isLoading = false);
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not refresh donations (HTTP ${response.statusCode}).'),
            ),
          );
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => isLoading = false);
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not connect to FastAPI.\n$e')),
        );
      }
    } finally {
      _isFetchingDonations = false;
    }
  }

  Future<void> submitDonationFeedback(dynamic donation) async {
    final donationId = donation['id'] ?? donation['donation_id'];
    if (donationId == null) return;

    int selectedRating = 5;
    final commentController = TextEditingController();
    final feedback = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Rate Food Pickup'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('How was the pickup experience?'),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: selectedRating,
                decoration: const InputDecoration(labelText: 'Rating (1–5 stars)'),
                items: List.generate(5, (index) => index + 1)
                    .map((value) => DropdownMenuItem<int>(
                          value: value,
                          child: Text('$value ${value == 1 ? 'star' : 'stars'}'),
                        ))
                    .toList(),
                onChanged: (value) {
                  if (value != null) setDialogState(() => selectedRating = value);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: commentController,
                maxLines: 3,
                maxLength: 1000,
                decoration: const InputDecoration(
                  labelText: 'Comment (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'rating': selectedRating,
                'comment': commentController.text.trim(),
              }),
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    );
    commentController.dispose();
    if (feedback == null) return;

    try {
      final response = await http.post(
        Uri.parse('$apiUrl/donations/$donationId/feedback'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.accessToken}',
        },
        body: jsonEncode(feedback),
      );
      if (!mounted) return;
      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) data = decoded;
      } catch (_) {}
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(response.statusCode == 201
              ? 'Thank you! Your feedback was submitted.'
              : (data['detail']?.toString() ?? 'Could not submit feedback.')),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not connect to the server.')),
      );
    }
  }

  Future<void> claimDonation(dynamic donation) async {
    final donationId = donation['id'] ?? donation['donation_id'];

    if (donationId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Donation ID not found')),
      );
      return;
    }

    final currentStatus =
        (donation['status'] ?? 'Available').toString().toLowerCase();
    if (currentStatus != 'available') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('This donation is already $currentStatus.')),
      );
      return;
    }

    final volunteerNameController = TextEditingController();
    final volunteerName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Claim Food Pickup'),
        content: TextField(
          controller: volunteerNameController,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Volunteer name',
            hintText: 'Enter your name',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.person),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final name = volunteerNameController.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('Please enter your name')),
                );
                return;
              }
              Navigator.pop(dialogContext, name);
            },
            child: const Text('Confirm Pickup'),
          ),
        ],
      ),
    );
    volunteerNameController.dispose();
    if (volunteerName == null || volunteerName.trim().isEmpty) return;

    try {
      final response = await http.post(
        Uri.parse('$apiUrl/donations/$donationId/claim'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.accessToken}',
        },
        body: jsonEncode({'volunteer_name': volunteerName.trim()}),
      );

      if (!mounted) return;
      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) data = decoded;
      } catch (_) {
        // Keep a fallback message if the server response is not JSON.
      }

      if (response.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(
            'Pickup claimed successfully by ${data['volunteer_name'] ?? volunteerName}!',
          )),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(
            data['detail']?.toString() ??
                'Could not claim pickup (HTTP ${response.statusCode}).',
          )),
        );
      }
      await loadDonations();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not connect to FastAPI: $e')),
      );
    }
  }

  Future<void> cancelDonationClaim(dynamic donation) async {
    final donationId = donation['id'] ?? donation['donation_id'];
    if (donationId == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel pickup claim?'),
        content: const Text('This will release the donation so another volunteer can claim it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep pickup')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Cancel claim')),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final response = await http.post(
        Uri.parse('$apiUrl/donations/$donationId/cancel-claim'),
        headers: {'Authorization': 'Bearer ${widget.accessToken}'},
      );
      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) data = decoded;
      } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.statusCode == 200
            ? 'Pickup claim cancelled. Donation is available again.'
            : (data['detail']?.toString() ?? 'Could not cancel pickup claim.'))),
      );
      await loadDonations();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not connect to the server.')),
      );
    }
  }

  // Start browser GPS sharing only after the volunteer presses the button.
  Future<void> startVolunteerLiveLocation(dynamic donation) async {
    final donationId = int.tryParse(
      (donation['id'] ?? donation['donation_id'] ?? '').toString(),
    );
    final volunteerName = (donation['volunteer_name'] ?? '').toString().trim();

    if (donationId == null || volunteerName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This claimed pickup has no volunteer name or valid ID.')),
      );
      return;
    }
    if (liveLocationSubscriptions.containsKey(donationId)) return;

    try {
      final locationStream = html.window.navigator.geolocation.watchPosition();
      late StreamSubscription<html.Geoposition> subscription;
      subscription = locationStream.listen(
        (position) async {
          final latitude = position.coords?.latitude;
          final longitude = position.coords?.longitude;
          if (latitude == null || longitude == null) return;

          try {
            final response = await http.post(
              Uri.parse('$apiUrl/donations/$donationId/live-location'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${widget.accessToken}',
              },
              body: jsonEncode({
                'volunteer_name': volunteerName,
                'latitude': latitude,
                'longitude': longitude,
              }),
            );

            if (!mounted) return;
            if (response.statusCode != 200) {
              final detail = (() {
                try {
                  return jsonDecode(response.body)['detail']?.toString();
                } catch (_) {
                  return null;
                }
              })();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(detail ?? 'Could not update live location (HTTP ${response.statusCode}).'),
                ),
              );
              await stopVolunteerLiveLocation(donationId, showMessage: false);
            }
          } catch (_) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not send GPS location to the server.')),
            );
          }
        },
        onError: (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('GPS permission/location error: $error')),
          );
          stopVolunteerLiveLocation(donationId, showMessage: false);
        },
      );

      if (!mounted) {
        await subscription.cancel();
        return;
      }
      setState(() {
        liveLocationSubscriptions[donationId] = subscription;
        activeLocationShares.add(donationId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Live location sharing started. You can stop it anytime.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not access GPS. Check browser location permission. $error')),
      );
    }
  }

  Future<void> stopVolunteerLiveLocation(
    int donationId, {
    bool showMessage = true,
  }) async {
    final subscription = liveLocationSubscriptions.remove(donationId);
    await subscription?.cancel();

    if (mounted) {
      setState(() => activeLocationShares.remove(donationId));
    }

    final donation = donations.cast<dynamic?>().firstWhere(
      (item) => item != null &&
          int.tryParse((item['id'] ?? item['donation_id'] ?? '').toString()) == donationId,
      orElse: () => null,
    );
    final volunteerName =
        (donation?['volunteer_name'] ?? '').toString().trim();

    if (volunteerName.isNotEmpty) {
      try {
        await http.delete(
          Uri.parse('$apiUrl/donations/$donationId/live-location').replace(
            queryParameters: {'volunteer_name': volunteerName},
          ),
          headers: {'Authorization': 'Bearer ${widget.accessToken}'},
        );
      } catch (_) {
        // Local sharing is stopped even if the server cannot be reached.
      }
    }

    if (showMessage && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Live location sharing stopped.')),
      );
    }
  }

  Widget _liveLocationControl(dynamic donation) {
    final donationId = int.tryParse(
      (donation['id'] ?? donation['donation_id'] ?? '').toString(),
    );
    if (donationId == null) return const SizedBox.shrink();

    final isSharing = activeLocationShares.contains(donationId);
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: isSharing
            ? () => stopVolunteerLiveLocation(donationId)
            : () => startVolunteerLiveLocation(donation),
        icon: Icon(isSharing ? Icons.location_off : Icons.my_location),
        label: Text(isSharing ? 'STOP SHARING LOCATION' : 'START LIVE LOCATION SHARING'),
        style: OutlinedButton.styleFrom(
          foregroundColor: isSharing ? Colors.red.shade700 : Colors.blue.shade700,
        ),
      ),
    );
  }

  // Scan the restaurant's QR code, then verify it with the existing backend PIN API.
  Future<void> completeDonation(dynamic donation) async {
    final donationId = donation['id'] ?? donation['donation_id'];

    if (donationId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Donation ID not found')),
      );
      return;
    }

    final scannedCode = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => const PickupQrScannerScreen(),
      ),
    );

    if (!mounted || scannedCode == null) return;

    final parts = scannedCode.split(':');
    if (parts.length != 3 ||
        parts[0] != 'FOODRESCUE' ||
        parts[1] != donationId.toString() ||
        !RegExp(r'^\d{6}$').hasMatch(parts[2])) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invalid QR code or QR belongs to another donation.'),
        ),
      );
      return;
    }

    try {
      final response = await http.post(
        Uri.parse('$apiUrl/donations/$donationId/complete'),
        headers: {
          'Authorization': 'Bearer ${widget.accessToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'pickup_pin': parts[2]}),
      );

      if (!mounted) return;

      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) data = decoded;
      } catch (_) {
        // Keep a fallback message for non-JSON responses.
      }

      if (response.statusCode == 200) {
        final foodName = (donation['food_name'] ?? donation['food'] ?? 'Food donation').toString();
        final quantity = (donation['quantity'] ?? 'Not specified').toString();
        final restaurant = (donation['restaurant_name'] ?? donation['restaurant'] ?? 'Not specified').toString();
        final volunteer = (donation['volunteer_name'] ?? 'Not specified').toString();
        final completedAt = DateTime.now().toLocal().toString().split('.').first;

        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.verified, color: Colors.green),
                SizedBox(width: 8),
                Expanded(child: Text('Pickup Receipt')),
              ],
            ),
            content: SelectableText(
              'FOOD RESCUE - PICKUP CONFIRMATION\n\n'
              'Donation ID: $donationId\n'
              'Food: $foodName\n'
              'Quantity: $quantity\n'
              'Restaurant: $restaurant\n'
              'Volunteer: $volunteer\n'
              'Completed at: $completedAt\n'
              'Status: COMPLETED',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  downloadPickupReceiptPdf(
                    donationId: donationId.toString(),
                    foodName: foodName,
                    quantity: quantity,
                    restaurant: restaurant,
                    volunteer: volunteer,
                    completedAt: completedAt,
                  );
                },
                child: const Text('DOWNLOAD PDF'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('CLOSE'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pickup completed successfully. Receipt generated.')),
        );
        await loadDonations();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              data['detail']?.toString() ??
                  'Could not complete pickup (HTTP ${response.statusCode}).',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not connect to FastAPI: $e')),
      );
    }
  }

  Widget _pickupWindowProgress(dynamic donation) {
    final start = DateTime.tryParse(
      (donation['pickup_start'] ?? '').toString().trim(),
    );
    final end = DateTime.tryParse(
      (donation['pickup_end'] ?? '').toString().trim(),
    );
    if (start == null || end == null || !end.isAfter(start)) {
      return const SizedBox.shrink();
    }

    final now = DateTime.now();
    final total = end.difference(start).inSeconds;
    final elapsed = now.difference(start).inSeconds;
    final progress = (elapsed / total).clamp(0.0, 1.0).toDouble();
    final remaining = end.difference(now);
    String formatDuration(Duration duration) {
      final totalMinutes = duration.inMinutes.abs();
      final hours = totalMinutes ~/ 60;
      final minutes = totalMinutes % 60;
      if (hours == 0) return '${minutes}m';
      if (minutes == 0) return '${hours}h';
      return '${hours}h ${minutes}m';
    }

    final status = (donation['status'] ?? 'Available').toString().toLowerCase();
    final isExpired = status == 'expired' || remaining.isNegative;
    final isUrgent = !isExpired && remaining <= const Duration(hours: 1);
    final color = isExpired
        ? Colors.red
        : (isUrgent ? Colors.orange : Colors.green);
    final message = isExpired
        ? 'Pickup window ended'
        : (now.isBefore(start)
            ? 'Pickup window opens in ${formatDuration(start.difference(now))}'
            : '${formatDuration(remaining)} remaining in pickup window');

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: progress,
            minHeight: 7,
            backgroundColor: Colors.grey.shade200,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ],
      ),
    );
  }

  Widget _donationDetail(IconData icon, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: Colors.green.shade700),
        const SizedBox(width: 10),
        SizedBox(
          width: 105,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    );
  }

  Widget _filterChip(String label) {
    final isSelected = selectedFilter == label;

    return FilterChip(
      label: Text(label),
      selected: isSelected,
      showCheckmark: true,
      onSelected: (_) {
        setState(() {
          selectedFilter = label;
        });
      },
    );
  }

  Widget _summaryTile(String label, int count, Color color) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Text(
              '$count',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  // Build map markers only for donations that have saved coordinates.
  List<Marker> get donationMapMarkers {
    final markers = <Marker>[];
    for (final donation in donations) {
      final latitude = double.tryParse((donation['latitude'] ?? '').toString());
      final longitude = double.tryParse((donation['longitude'] ?? '').toString());
      if (latitude == null || longitude == null || latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) continue;
      markers.add(Marker(
        point: LatLng(latitude, longitude), width: 44, height: 50,
        child: GestureDetector(
          onTap: () => setState(() => selectedMapDonation = Map<String, dynamic>.from(donation)),
          child: const Icon(Icons.location_on, color: Colors.red, size: 42),
        ),
      ));
    }
    return markers;
  }

  LatLng get donationMapCenter => donationMapMarkers.isNotEmpty
      ? donationMapMarkers.first.point
      : const LatLng(12.9716, 77.5946);

  Widget _buildDonationLocationsMap() {
    final markers = donationMapMarkers;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Donation Pickup Locations',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Text(
          markers.isEmpty
              ? 'No saved pickup locations yet.'
              : '${markers.length} saved pickup location(s). Tap a marker for donation details.',
          style: TextStyle(color: Colors.grey.shade700),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: 280,
            width: double.infinity,
            child: FlutterMap(
              options: MapOptions(initialCenter: donationMapCenter, initialZoom: 11),
              children: [
                TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.foodrescue.app'),
                MarkerLayer(markers: markers),
              ],
            ),
          ),
        ),
        if (selectedMapDonation != null) ...[
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (selectedMapDonation!['food_name'] ?? 'Food donation').toString(),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Donation #${selectedMapDonation!['id'] ?? selectedMapDonation!['donation_id'] ?? 'N/A'}'
                    ' • Qty: ${selectedMapDonation!['quantity'] ?? 'Not specified'}'
                    ' • ${(selectedMapDonation!['status'] ?? 'Available').toString()}',
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        final lat = double.tryParse(
                          (selectedMapDonation!['latitude'] ?? '').toString(),
                        );
                        final lng = double.tryParse(
                          (selectedMapDonation!['longitude'] ?? '').toString(),
                        );
                        if (lat == null || lng == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Pickup coordinates are unavailable.'),
                            ),
                          );
                          return;
                        }
                        final url = Uri.https(
                          'www.google.com',
                          '/maps/dir/',
                          {
                            'api': '1',
                            'destination': '$lat,$lng',
                            'travelmode': 'driving',
                          },
                        );
                        html.window.open(url.toString(), '_blank');
                      },
                      icon: const Icon(Icons.directions),
                      label: const Text('Get Directions'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _csvEscapeDonationValue(dynamic value) {
    final valueText = (value ?? '').toString();
    return '"${valueText.replaceAll('"', '""')}"';
  }

  void _exportFilteredDonationsCsv() {
    final items = filteredDonations;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No matching donations to export.')),
      );
      return;
    }

    final rows = <List<dynamic>>[
      [
        'Donation ID', 'Food Name', 'Quantity', 'Restaurant', 'Location',
        'Status', 'Volunteer Name', 'Claimed At', 'Completed At',
        'Pickup Start', 'Pickup End', 'Details Complete', 'Missing Details',
      ],
      ...items.map((item) {
        final requiredValues = [
          item['food_name'],
          item['quantity'],
          item['pickup_location'] ?? item['location'] ?? item['address'],
          item['pickup_start'],
          item['pickup_end'],
        ];
        const detailLabels = [
          'Food name',
          'Quantity',
          'Pickup location',
          'Pickup start',
          'Pickup end',
        ];
        final completeCount = requiredValues.where((value) =>
            value != null && value.toString().trim().isNotEmpty).length;
        final missingDetails = <String>[
          for (var detailIndex = 0;
              detailIndex < requiredValues.length;
              detailIndex++)
            if (requiredValues[detailIndex] == null ||
                requiredValues[detailIndex].toString().trim().isEmpty)
              detailLabels[detailIndex],
        ];
        return <dynamic>[
          item['id'] ?? item['donation_id'] ?? '',
          item['food_name'] ?? '',
          item['quantity'] ?? '',
          item['restaurant_name'] ?? item['restaurant'] ?? item['donor_name'] ?? '',
          item['pickup_location'] ?? item['location'] ?? item['address'] ?? '',
          item['status'] ?? '',
          item['volunteer_name'] ?? '',
          item['claimed_at'] ?? item['claim_time'] ?? '',
          item['completed_at'] ?? item['completion_time'] ?? '',
          item['pickup_start'] ?? '',
          item['pickup_end'] ?? '',
          '$completeCount/5',
          missingDetails.isEmpty ? 'None' : missingDetails.join('; '),
        ];
      }),
    ];

    final csv = rows
        .map((row) => row.map(_csvEscapeDonationValue).join(','))
        .join('\r\n');
    final bytes = utf8.encode('\uFEFF$csv');
    final blob = html.Blob([bytes], 'text/csv;charset=utf-8;');
    final url = html.Url.createObjectUrlFromBlob(blob);
    html.AnchorElement(href: url)
      ..setAttribute('download', 'food_rescue_donation_list.csv')
      ..click();
    html.Url.revokeObjectUrl(url);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Exported ${items.length} matching donations.')),
    );
  }

  void _exportFilteredDonationsJson() {
    final items = filteredDonations;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No matching donations to export.')),
      );
      return;
    }

    final jsonText = const JsonEncoder.withIndent('  ').convert(items);
    final bytes = utf8.encode(jsonText);
    final blob = html.Blob([bytes], 'application/json;charset=utf-8;');
    final url = html.Url.createObjectUrlFromBlob(blob);
    html.AnchorElement(href: url)
      ..setAttribute('download', 'food_rescue_donations.json')
      ..click();
    html.Url.revokeObjectUrl(url);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Exported ${items.length} donations as JSON.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.userRole.toLowerCase() == 'ngo'
              ? 'NGO Dashboard'
              : 'Volunteer Dashboard',
        ),
        actions: [
          if (widget.userRole.toLowerCase() == 'ngo')
            IconButton(
              tooltip: 'NGO demand insights',
              icon: const Icon(Icons.insights),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => NgoDemandInsightsScreen(
                      accessToken: widget.accessToken,
                    ),
                  ),
                );
              },
            ),
          IconButton(
            tooltip: 'Download filtered donation report',
            icon: const Icon(Icons.description_outlined),
            onPressed: isLoading
                ? null
                : () {
                    final items = filteredDonations;
                    if (items.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('No donations to export.')),
                      );
                      return;
                    }
                    String valueOf(dynamic value) =>
                        (value ?? '').toString().replaceAll(RegExp(r'[\\r\\n]+'), ' ').trim();
                    final lines = <String>[
                      'FOOD RESCUE - FILTERED DONATION REPORT',
                      'Generated: ${DateTime.now()}',
                      'Donations: ${items.length}',
                      'Total quantity: ${items.fold<double>(0, (sum, item) => sum + (double.tryParse(item['quantity']?.toString() ?? '') ?? 0))}',
                      'Complete details: ${items.where((item) => (item['food_name'] ?? item['foodName'] ?? '').toString().trim().isNotEmpty && (item['quantity'] ?? '').toString().trim().isNotEmpty && (item['pickup_location'] ?? item['location'] ?? '').toString().trim().isNotEmpty).length}',
                      '',
                      'STATUS SUMMARY',
                      ...(() {
                        final summary = <String, int>{};
                        for (final item in items) {
                          final status = (item['status'] ?? 'Unknown').toString();
                          summary[status] = (summary[status] ?? 0) + 1;
                        }
                        return summary.entries
                            .map((entry) => '${entry.key}: ${entry.value}');
                      })(),
                      '',
                      'FOOD CATEGORY SUMMARY',
                      ...(() {
                        final categories = <String, int>{};
                        for (final item in items) {
                          final category = (item['food_category'] ?? item['category'] ?? 'Uncategorised')
                              .toString()
                              .trim();
                          final label = category.isEmpty ? 'Uncategorised' : category;
                          categories[label] = (categories[label] ?? 0) + 1;
                        }
                        return categories.entries
                            .map((entry) => '${entry.key}: ${entry.value}');
                      })(),
                      '',
                      'RESTAURANT SUMMARY',
                      ...(() {
                        final restaurants = <String, int>{};
                        for (final item in items) {
                          final rawName = (item['restaurant_name'] ?? item['restaurant'] ?? 'Unknown restaurant')
                              .toString()
                              .trim();
                          final name = rawName.isEmpty ? 'Unknown restaurant' : rawName;
                          restaurants[name] = (restaurants[name] ?? 0) + 1;
                        }
                        return restaurants.entries
                            .map((entry) => '${entry.key}: ${entry.value} donations');
                      })(),
                      '',
                      'DATA QUALITY SUMMARY',
                      ...(() {
                        final missing = <String, int>{
                          'Food name': 0,
                          'Quantity': 0,
                          'Description': 0,
                          'Pickup location': 0,
                          'Pickup start time': 0,
                          'Pickup end time': 0,
                        };
                        for (final item in items) {
                          if ((item['food_name'] ?? item['foodName'] ?? '').toString().trim().isEmpty) missing['Food name'] = missing['Food name']! + 1;
                          if ((item['quantity'] ?? '').toString().trim().isEmpty) missing['Quantity'] = missing['Quantity']! + 1;
                          if ((item['description'] ?? item['food_description'] ?? item['notes'] ?? '').toString().trim().isEmpty) missing['Description'] = missing['Description']! + 1;
                          if ((item['pickup_location'] ?? item['location'] ?? '').toString().trim().isEmpty) missing['Pickup location'] = missing['Pickup location']! + 1;
                          if ((item['pickup_start'] ?? '').toString().trim().isEmpty) missing['Pickup start time'] = missing['Pickup start time']! + 1;
                          if ((item['pickup_end'] ?? '').toString().trim().isEmpty) missing['Pickup end time'] = missing['Pickup end time']! + 1;
                        }
                        return missing.entries.map((entry) => '${entry.key} missing: ${entry.value}');
                      })(),
                      '',
                      'DONATION DETAILS',
                      '',
                    ];
                    for (final item in items) {
                      lines.addAll([
                        'Donation ID: ${valueOf(item['id'] ?? item['donation_id'])}',
                        'Food: ${valueOf(item['food_name'] ?? item['foodName'])}',
                        'Food category: ${valueOf(item['food_category'] ?? item['category'])}',
                        'Description: ${valueOf(item['description'] ?? item['food_description'] ?? item['notes'])}',
                        'Quantity: ${valueOf(item['quantity'])}',
                        'Status: ${valueOf(item['status'])}',
                        'Restaurant: ${valueOf(item['restaurant_name'] ?? item['restaurant'])}',
                        'Pickup location: ${valueOf(item['pickup_location'] ?? item['location'])}',
                        'Pickup starts: ${valueOf(item['pickup_start'])}',
                        'Pickup ends: ${valueOf(item['pickup_end'])}',
                        'Volunteer: ${valueOf(item['volunteer_name'])}',
                        'Posted at: ${valueOf(item['created_at'])}',
                        'Missing details: ${<String>[
                          if (valueOf(item['food_name'] ?? item['foodName']).isEmpty) 'Food name',
                          if (valueOf(item['quantity']).isEmpty) 'Quantity',
                          if (valueOf(item['description'] ?? item['food_description'] ?? item['notes']).isEmpty) 'Description',
                          if (valueOf(item['pickup_location'] ?? item['location']).isEmpty) 'Pickup location',
                          if (valueOf(item['pickup_start']).isEmpty) 'Pickup start time',
                          if (valueOf(item['pickup_end']).isEmpty) 'Pickup end time',
                        ].join(', ').isEmpty ? 'None' : <String>[
                          if (valueOf(item['food_name'] ?? item['foodName']).isEmpty) 'Food name',
                          if (valueOf(item['quantity']).isEmpty) 'Quantity',
                          if (valueOf(item['description'] ?? item['food_description'] ?? item['notes']).isEmpty) 'Description',
                          if (valueOf(item['pickup_location'] ?? item['location']).isEmpty) 'Pickup location',
                          if (valueOf(item['pickup_start']).isEmpty) 'Pickup start time',
                          if (valueOf(item['pickup_end']).isEmpty) 'Pickup end time',
                        ].join(', ')}',
                        '----------------------------------------',
                      ]);
                    }
                    final blob = html.Blob(
                      [lines.join('\\n')],
                      'text/plain;charset=utf-8',
                    );
                    final url = html.Url.createObjectUrlFromBlob(blob);
                    html.AnchorElement(href: url)
                      ..setAttribute('download', 'food_rescue_filtered_report.txt')
                      ..click();
                    html.Url.revokeObjectUrl(url);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Downloaded report for ${items.length} donations.')),
                    );
                  },
          ),
          IconButton(
            tooltip: 'Copy filtered donation summary',
            icon: const Icon(Icons.summarize_outlined),
            onPressed: isLoading
                ? null
                : () async {
                    final items = filteredDonations;
                    if (items.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('No donations to summarize.')),
                      );
                      return;
                    }
                    final counts = <String, int>{};
                    var totalQuantity = 0.0;
                    for (final item in items) {
                      final status = (item['status'] ?? 'Unknown').toString();
                      counts[status] = (counts[status] ?? 0) + 1;
                      final rawQuantity = item['quantity'];
                      totalQuantity += double.tryParse(rawQuantity?.toString() ?? '') ?? 0;
                    }
                    final lines = <String>[
                      'FOOD RESCUE – FILTERED DONATION SUMMARY',
                      'Donations shown: ${items.length}',
                      'Total quantity: ${totalQuantity % 1 == 0 ? totalQuantity.toInt() : totalQuantity}',
                      '',
                      'Status breakdown:',
                      ...counts.entries.map((entry) => '${entry.key}: ${entry.value}'),
                    ];
                    try {
                      await html.window.navigator.clipboard?.writeText(lines.join('\n'));
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Donation summary copied.')),
                      );
                    } catch (error) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Could not copy the summary.')),
                      );
                    }
                  },
          ),
          IconButton(
            tooltip: 'Copy filtered donation IDs',
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: isLoading
                ? null
                : () async {
                    final ids = filteredDonations
                        .map((item) => (item['id'] ?? item['donation_id'] ?? '').toString())
                        .where((id) => id.trim().isNotEmpty)
                        .toList();
                    if (ids.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('No donation IDs to copy.')),
                      );
                      return;
                    }
                    try {
                      await html.window.navigator.clipboard?.writeText(ids.join(', '));
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Copied ${ids.length} donation IDs.')),
                      );
                    } catch (error) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Could not copy donation IDs.')),
                      );
                    }
                  },
          ),
          IconButton(
            tooltip: 'Export filtered donations to CSV',
            icon: const Icon(Icons.download),
            onPressed: isLoading ? null : _exportFilteredDonationsCsv,
          ),
          IconButton(
            tooltip: 'Export filtered donations as JSON',
            icon: const Icon(Icons.data_object),
            onPressed: isLoading ? null : _exportFilteredDonationsJson,
          ),
          IconButton(
            tooltip: 'Refresh donation tracking',
            icon: const Icon(Icons.refresh),
            onPressed: () => loadDonations(showLoading: true),
          ),
          TextButton(
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                builder: (sheetContext) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        leading: const Icon(Icons.volunteer_activism),
                        title: const Text('Register as NGO'),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          Navigator.push(context, MaterialPageRoute(
                            builder: (_) => const UserRegisterScreen(role: 'NGO'),
                          ));
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.person),
                        title: const Text('Register as Volunteer'),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          Navigator.push(context, MaterialPageRoute(
                            builder: (_) => const UserRegisterScreen(role: 'Volunteer'),
                          ));
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
            child: const Text('Register'),
          ),
          IconButton(
            tooltip: 'Refresh donations',
            icon: const Icon(Icons.refresh),
            onPressed: isLoading
                ? null
                : () async {
                    await loadDonations();
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Donation list refreshed')),
                    );
                  },
          ),
          IconButton(
            tooltip: 'Notifications',
            icon: const UnreadNotificationIcon(),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const NotificationsScreen(),
                ),
              );
            },
          ),
        ],
      ),

      body: isLoading
          ? const Center(
              child:
                  CircularProgressIndicator(),
            )
          : donations.isEmpty
              ? const Center(
                  child: Text(
                    'No food donations available.',
                    style: TextStyle(
                      fontSize: 18,
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: loadDonations,

                  child: ListView.builder(
                    padding:
                        const EdgeInsets.all(16),

                    itemCount: filteredDonations.length + 1,
                    itemBuilder: (context, index) {
                      // Show summary statistics and filters before the donation cards.
                      if (index == 0) {
                        final total = donations.length;
                        final available = donations.where((d) =>
                            (d['status'] ?? 'Available')
                                .toString()
                                .toLowerCase() == 'available').length;
                        final claimed = donations.where((d) =>
                            (d['status'] ?? '')
                                .toString()
                                .toLowerCase() == 'claimed').length;
                        final completed = donations.where((d) =>
                            (d['status'] ?? '')
                                .toString()
                                .toLowerCase() == 'completed').length;
                        final expired = donations.where((d) =>
                            (d['status'] ?? '')
                                .toString()
                                .toLowerCase() == 'expired').length;
                        int summaryDetailsScore(dynamic d) {
                          final fields = [
                            d['food_name'],
                            d['quantity'],
                            d['pickup_location'] ?? d['location'] ?? d['address'],
                            d['pickup_start'],
                            d['pickup_end'],
                          ];
                          return fields
                              .where((value) =>
                                  value != null &&
                                  value.toString().trim().isNotEmpty)
                              .length;
                        }

                        final donationsWithCompleteDetails = donations
                            .where((d) => summaryDetailsScore(d) == 5)
                            .length;
                        final averageDetailsPercentage = donations.isEmpty
                            ? 0
                            : ((donations.fold<int>(
                                          0,
                                          (sum, d) => sum + summaryDetailsScore(d),
                                        ) /
                                        (donations.length * 5)) *
                                    100)
                                .round();
                        final donationsMissingOrInvalidQuantity =
                            donations.where((d) {
                          final itemStatus = (d['status'] ?? 'available')
                              .toString()
                              .toLowerCase();
                          final rawQuantity =
                              (d['quantity'] ?? '').toString().trim();
                          final match =
                              RegExp(r'-?\d+(?:\.\d+)?').firstMatch(rawQuantity);
                          final quantity = match == null
                              ? null
                              : double.tryParse(match.group(0)!);
                          return (itemStatus == 'available' ||
                                  itemStatus == 'claimed') &&
                              (quantity == null || quantity <= 0);
                        }).length;
                        final donationsMissingFoodDescription =
                            donations.where((d) {
                          final itemStatus = (d['status'] ?? 'available')
                              .toString()
                              .toLowerCase();
                          final description = (d['description'] ??
                                  d['food_description'] ??
                                  d['notes'] ??
                                  '')
                              .toString()
                              .trim();
                          return (itemStatus == 'available' ||
                                  itemStatus == 'claimed') &&
                              description.isEmpty;
                        }).length;
                        final donationsMissingPickupDetails =
                            donations.where((d) {
                          final itemStatus = (d['status'] ?? '')
                              .toString()
                              .toLowerCase();
                          final pickupLocation = (d['pickup_location'] ??
                                  d['location'] ??
                                  d['address'] ??
                                  '')
                              .toString()
                              .trim();
                          final pickupStart =
                              (d['pickup_start'] ?? '').toString().trim();
                          final pickupEnd =
                              (d['pickup_end'] ?? '').toString().trim();
                          return (itemStatus == 'available' ||
                                  itemStatus == 'claimed') &&
                              (pickupLocation.isEmpty ||
                                  pickupStart.isEmpty ||
                                  pickupEnd.isEmpty);
                        }).length;
                        final nowForPostedCount = DateTime.now();
                        final postedLast24Hours = donations.where((d) {
                          final createdRaw = (d['created_at'] ??
                                  d['createdAt'] ??
                                  d['created_on'] ??
                                  '')
                              .toString()
                              .trim();
                          final createdAt =
                              DateTime.tryParse(createdRaw)?.toLocal();
                          return createdAt != null &&
                              !createdAt.isAfter(nowForPostedCount) &&
                              !createdAt.isBefore(
                                nowForPostedCount.subtract(
                                  const Duration(hours: 24),
                                ),
                              );
                        }).length;
                        final nowForPickupEnd = DateTime.now();
                        final next24Hours = nowForPickupEnd.add(
                          const Duration(hours: 24),
                        );
                        final pickupEndingNext24Hours = donations.where((d) {
                          final itemStatus = (d['status'] ?? '')
                              .toString()
                              .toLowerCase();
                          final pickupEnd = DateTime.tryParse(
                            (d['pickup_end'] ?? '').toString().trim(),
                          )?.toLocal();
                          return (itemStatus == 'available' ||
                                  itemStatus == 'claimed') &&
                              pickupEnd != null &&
                              !pickupEnd.isBefore(nowForPickupEnd) &&
                              !pickupEnd.isAfter(next24Hours);
                        }).length;
                        double readQuantity(dynamic donation) {
                          final raw = (donation['quantity'] ?? '').toString();
                          final match =
                              RegExp(r'-?\\d+(?:\\.\\d+)?').firstMatch(raw);
                          return match == null
                              ? 0
                              : (double.tryParse(match.group(0)!) ?? 0);
                        }

                        final smallQuantityCount = donations
                            .where((d) => readQuantity(d) >= 1 && readQuantity(d) <= 5)
                            .length;
                        final mediumQuantityCount = donations
                            .where((d) => readQuantity(d) >= 6 && readQuantity(d) < 20)
                            .length;
                        final bulkQuantityCount = donations
                            .where((d) => readQuantity(d) >= 20)
                            .length;
                        final withVolunteer = donations.where((d) {
                          final itemStatus = (d['status'] ?? '')
                              .toString()
                              .toLowerCase();
                          final volunteerName =
                              (d['volunteer_name'] ?? '').toString().trim();
                          return (itemStatus == 'claimed' ||
                                  itemStatus == 'completed') &&
                              volunteerName.isNotEmpty;
                        }).length;
                        final claimedWithoutVolunteer = donations.where((d) {
                          final itemStatus = (d['status'] ?? '')
                              .toString()
                              .toLowerCase();
                          final volunteerName =
                              (d['volunteer_name'] ?? '').toString().trim();
                          return itemStatus == 'claimed' &&
                              volunteerName.isEmpty;
                        }).length;
                        final claimedOrCompleted = donations.where((d) {
                          final itemStatus = (d['status'] ?? '')
                              .toString()
                              .toLowerCase();
                          return itemStatus == 'claimed' ||
                              itemStatus == 'completed';
                        }).length;
                        final volunteerCoverage = claimedOrCompleted == 0
                            ? 0.0
                            : withVolunteer / claimedOrCompleted;

                        return Card(
                          elevation: 2,
                          margin: const EdgeInsets.only(bottom: 20),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.userRole.toLowerCase() == 'ngo'
                                      ? 'NGO Donation Overview'
                                      : 'Volunteer Pickup Summary',
                                  style: const TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Showing ${filteredDonations.length} of $total donations',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Theme.of(context).colorScheme.secondary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    _summaryTile('Total', total, Colors.blue),
                                    _summaryTile('Available', available, Colors.green),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile('Claimed', claimed, Colors.orange),
                                    _summaryTile('Completed', completed, Colors.teal),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile('Expired', expired, Colors.red),
                                    const Expanded(child: SizedBox()),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile(
                                      'Pickup ending in 24h',
                                      pickupEndingNext24Hours,
                                      Colors.deepOrange,
                                    ),
                                    const Expanded(child: SizedBox()),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile(
                                      'Missing pickup details',
                                      donationsMissingPickupDetails,
                                      Colors.redAccent,
                                    ),
                                    const Expanded(child: SizedBox()),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile(
                                      'Missing food description',
                                      donationsMissingFoodDescription,
                                      Colors.deepOrange,
                                    ),
                                    const Expanded(child: SizedBox()),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile(
                                      'Missing or invalid quantity',
                                      donationsMissingOrInvalidQuantity,
                                      Colors.deepPurple,
                                    ),
                                    const Expanded(child: SizedBox()),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile(
                                      'Complete details',
                                      donationsWithCompleteDetails,
                                      Colors.teal,
                                    ),
                                    _summaryTile(
                                      'Average details',
                                      averageDetailsPercentage,
                                      Colors.blue,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Average details score is out of 100%, based on five required fields per donation.',
                                  style: TextStyle(fontSize: 11),
                                ),
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: LinearProgressIndicator(
                                    value: averageDetailsPercentage / 100,
                                    minHeight: 10,
                                    backgroundColor:
                                        Theme.of(context).colorScheme.surfaceContainerHighest,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile(
                                      'Posted in last 24h',
                                      postedLast24Hours,
                                      Colors.indigo,
                                    ),
                                    const Expanded(child: SizedBox()),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile('Small (1–5)', smallQuantityCount, Colors.blueGrey),
                                    _summaryTile('Medium (6–19)', mediumQuantityCount, Colors.deepPurple),
                                    _summaryTile('Bulk (20+)', bulkQuantityCount, Colors.indigo),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _summaryTile(
                                      'Volunteer Assigned',
                                      withVolunteer,
                                      Colors.indigo,
                                    ),
                                    _summaryTile(
                                      'No Volunteer',
                                      claimedWithoutVolunteer,
                                      Colors.deepOrange,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        const Text(
                                          'Volunteer Assignment Coverage',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                        Text(
                                          '${(volunteerCoverage * 100).toStringAsFixed(0)}%',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 7),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: LinearProgressIndicator(
                                        value: volunteerCoverage.clamp(0.0, 1.0),
                                        minHeight: 9,
                                        backgroundColor:
                                            Colors.grey.withValues(alpha: 0.18),
                                        color: Colors.indigo,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '$withVolunteer of $claimedOrCompleted claimed/completed donations have a volunteer assigned',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.grey.shade700,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 18),
                                Builder(
                                  builder: (context) {
                                    final completionRate = total == 0
                                        ? 0.0
                                        : completed / total;
                                    return Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            const Text(
                                              'Donation completion rate',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            Text(
                                              '${(completionRate * 100).toStringAsFixed(1)}%',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(8),
                                          child: LinearProgressIndicator(
                                            value: completionRate,
                                            minHeight: 10,
                                            backgroundColor: Colors.grey.shade200,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          '$completed of $total donations completed',
                                          style: TextStyle(
                                            color: Colors.grey.shade700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 22),
                                _buildDonationLocationsMap(),
                                const SizedBox(height: 18),
                                Card(
                                  color: Colors.green.shade50,
                                  elevation: 0,
                                  child: ExpansionTile(
                                    leading: const Icon(
                                      Icons.health_and_safety,
                                      color: Colors.green,
                                    ),
                                    title: const Text(
                                      'Food Safety & Handling Guidelines',
                                      style: TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                    subtitle: const Text(
                                      'Check before accepting, transporting or distributing food',
                                    ),
                                    children: const [
                                      _FoodSafetyGuideline(
                                        icon: Icons.inventory_2_outlined,
                                        text: 'Check that food containers are clean, closed and undamaged.',
                                      ),
                                      _FoodSafetyGuideline(
                                        icon: Icons.schedule,
                                        text: 'Confirm preparation and pickup times. Do not distribute food when its safe time limit is unknown or has passed.',
                                      ),
                                      _FoodSafetyGuideline(
                                        icon: Icons.thermostat,
                                        text: 'Keep hot and cold foods at appropriate safe temperatures during storage and transport.',
                                      ),
                                      _FoodSafetyGuideline(
                                        icon: Icons.visibility_outlined,
                                        text: 'Do not distribute food with signs of spoilage, contamination or damaged packaging.',
                                      ),
                                      _FoodSafetyGuideline(
                                        icon: Icons.clean_hands,
                                        text: 'Wash hands and use clean utensils and surfaces when handling food.',
                                      ),
                                      _FoodSafetyGuideline(
                                        icon: Icons.report_gmailerrorred_outlined,
                                        text: 'When in doubt, do not distribute the food. Follow local food-safety requirements and contact the restaurant.',
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 22),
                                const Divider(),
                                const SizedBox(height: 12),
                                const Text(
                                  'Filter donations',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    _filterChip('All'),
                                    _filterChip('Saved'),
                                    _filterChip('Available'),
                                    _filterChip('Expiring Soon'),
                                    _filterChip('Pickup Today'),
                                    _filterChip('Pickup Tomorrow'),
                                    _filterChip('Pickup This Week'),
                                    _filterChip('Pickup Next 24 Hours'),
                                    _filterChip('Claim History'),
                                    _filterChip('Claimed Without Volunteer'),
                                    _filterChip('With Volunteer Assigned'),
                                    _filterChip('Posted Yesterday'),
                                    _filterChip('Posted This Week'),
                                    _filterChip('Posted This Month'),
                                    _filterChip('Posted Last 7 Days'),
                                    _filterChip('Posted Last 30 Days'),
                                    _filterChip('Missing or Invalid Quantity'),
                                    _filterChip('Medium Quantity (6-19)'),
                                    _filterChip('Small Quantity (1-5)'),
                                    _filterChip('Bulk Quantity (20+)'),
                                    _filterChip('Posted Today'),
                                    _filterChip('Claimed Today'),
                                    _filterChip('Claimed This Week'),
                                    _filterChip('Completed Today'),
                                    _filterChip('Completed This Week'),
                                    _filterChip('Overdue Pickup'),
                                    _filterChip('Missing Pickup Details'),
                                    _filterChip('Incomplete Donation Details'),
                                    _filterChip('Complete Donation Details'),
                                    _filterChip('With Food Description'),
                                    _filterChip('Missing Food Description'),
                                    _filterChip('Starting Soon'),
                                    _filterChip('Pickup Starting in 2-4 Hours'),
                                    _filterChip('Pickup Starting in 4-8 Hours'),
                                    _filterChip('Pickup Window Active'),
                                    _filterChip('Pickup Ending in Next 24 Hours'),
                                    _filterChip('Pickup Ending This Week'),
                                    _filterChip('Pickup Ending Tomorrow'),
                                    _filterChip('Pickup Ending Today'),
                                    _filterChip('Pickup Ending in 2-6 Hours'),
                                    _filterChip('Pickup Ending Soon'),
                                    _filterChip('Needs Attention'),
                                    _filterChip('Claimed'),
                                    _filterChip('Completed'),
                                    _filterChip('Expired'),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                TextField(
                                  controller: searchController,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    labelText: 'Search donations',
                                    hintText: 'Food, ID, restaurant, location, volunteer or description',
                                    prefixIcon: const Icon(Icons.search),
                                    suffixIcon: searchController.text.isEmpty
                                        ? null
                                        : IconButton(
                                            tooltip: 'Clear search',
                                            icon: const Icon(Icons.clear),
                                            onPressed: () {
                                              searchController.clear();
                                              setState(() {});
                                            },
                                          ),
                                    border: const OutlineInputBorder(),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                DropdownButtonFormField<String>(
                                  value: selectedSort,
                                  decoration: const InputDecoration(
                                    labelText: 'Sort donations by',
                                    prefixIcon: Icon(Icons.sort),
                                    border: OutlineInputBorder(),
                                  ),
                                  items: const [
                                    DropdownMenuItem(value: 'Priority', child: Text('Smart priority')),
                                    DropdownMenuItem(value: 'Most Complete Details', child: Text('Most complete details')),
                                    DropdownMenuItem(value: 'Least Complete Details', child: Text('Least complete details')),
                                    DropdownMenuItem(value: 'Recently Claimed', child: Text('Recently claimed')),
                                    DropdownMenuItem(value: 'Recently Completed', child: Text('Recently completed')),
                                    DropdownMenuItem(value: 'Earliest Pickup Start', child: Text('Earliest pickup start')),
                                    DropdownMenuItem(value: 'Latest Pickup Start', child: Text('Latest pickup start')),
                                    DropdownMenuItem(value: 'Newest', child: Text('Newest first')),
                                    DropdownMenuItem(value: 'Oldest', child: Text('Oldest first')),
                                    DropdownMenuItem(value: 'Largest Quantity', child: Text('Largest quantity')),
                                    DropdownMenuItem(value: 'Smallest Quantity', child: Text('Smallest quantity')),
                                    DropdownMenuItem(value: 'Food Category A-Z', child: Text('Food category A–Z')),
                                    DropdownMenuItem(value: 'Food Category Z-A', child: Text('Food category Z–A')),
                                    DropdownMenuItem(value: 'Food Name A-Z', child: Text('Food name A–Z')),
                                    DropdownMenuItem(value: 'Food Name Z-A', child: Text('Food name Z–A')),
                                    DropdownMenuItem(value: 'Restaurant A-Z', child: Text('Restaurant A–Z')),
                                    DropdownMenuItem(value: 'Restaurant Z-A', child: Text('Restaurant Z–A')),
                                    DropdownMenuItem(value: 'Pickup Location A-Z', child: Text('Pickup location A–Z')),
                                    DropdownMenuItem(value: 'Pickup Location Z-A', child: Text('Pickup location Z–A')),
                                    DropdownMenuItem(value: 'Volunteer A-Z', child: Text('Volunteer A–Z')),
                                    DropdownMenuItem(value: 'Volunteer Z-A', child: Text('Volunteer Z–A')),
                                    DropdownMenuItem(value: 'Earliest Pickup Deadline', child: Text('Earliest pickup deadline')),
                                    DropdownMenuItem(value: 'Latest Pickup Deadline', child: Text('Latest pickup deadline')),
                                  ],
                                  onChanged: (value) {
                                    if (value == null) return;
                                    setState(() => selectedSort = value);
                                  },
                                ),
                                const SizedBox(height: 12),
                                DropdownButtonFormField<String>(
                                  value: selectedFoodCategory,
                                  decoration: const InputDecoration(
                                    labelText: 'Filter by food category',
                                    prefixIcon: Icon(Icons.restaurant_menu),
                                    border: OutlineInputBorder(),
                                  ),
                                  items: const [
                                    DropdownMenuItem(value: 'All Food Types', child: Text('All food types')),
                                    DropdownMenuItem(value: 'Rice & Grains', child: Text('Rice & grains')),
                                    DropdownMenuItem(value: 'Vegetables', child: Text('Vegetables')),
                                    DropdownMenuItem(value: 'Fruits', child: Text('Fruits')),
                                    DropdownMenuItem(value: 'Dairy', child: Text('Dairy')),
                                    DropdownMenuItem(value: 'Bread & Bakery', child: Text('Bread & bakery')),
                                    DropdownMenuItem(value: 'Other', child: Text('Other')),
                                  ],
                                  onChanged: (value) {
                                    if (value == null) return;
                                    setState(() => selectedFoodCategory = value);
                                  },
                                ),
                                const SizedBox(height: 10),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    icon: const Icon(Icons.filter_alt_off),
                                    label: const Text('Reset all filters'),
                                    onPressed: () {
                                      setState(() {
                                        searchController.clear();
                                        selectedFilter = 'All';
                                        selectedFoodCategory = 'All Food Types';
                                        selectedSort = 'Priority';
                                      });
                                    },
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Card(
                                  margin: EdgeInsets.zero,
                                  color: Colors.green.shade50,
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Food Category Summary',
                                          style: TextStyle(fontWeight: FontWeight.bold),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: foodCategoryCounts.entries.map((entry) {
                                            return ActionChip(
                                              avatar: const Icon(Icons.restaurant, size: 16),
                                              label: Text(
                                                '${entry.key}: ${entry.value} '
                                                '(${donations.isEmpty ? 0 : (entry.value / donations.length * 100).toStringAsFixed(1)}%)',
                                              ),
                                              visualDensity: VisualDensity.compact,
                                              onPressed: () {
                                                setState(() {
                                                  selectedFoodCategory =
                                                      selectedFoodCategory == entry.key
                                                          ? 'All Food Types'
                                                          : entry.key;
                                                });
                                              },
                                            );
                                          }).toList(),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }

                      final donation = filteredDonations[index - 1];
                      final requiredDonationDetails = [
                        donation['food_name'],
                        donation['quantity'],
                        donation['pickup_location'] ?? donation['location'],
                        donation['pickup_start'],
                        donation['pickup_end'],
                      ];
                      final completedDonationDetails =
                          requiredDonationDetails.where((value) =>
                              value != null && value.toString().trim().isNotEmpty).length;
                      const donationDetailLabels = [
                        'Food name',
                        'Quantity',
                        'Pickup location',
                        'Pickup start',
                        'Pickup end',
                      ];
                      final missingDonationDetails = <String>[
                        for (var detailIndex = 0;
                            detailIndex < requiredDonationDetails.length;
                            detailIndex++)
                          if (requiredDonationDetails[detailIndex] == null ||
                              requiredDonationDetails[detailIndex]
                                  .toString()
                                  .trim()
                                  .isEmpty)
                            donationDetailLabels[detailIndex],
                      ];

                      return Card(
                        elevation: 3,
                        margin: const EdgeInsets.only(bottom: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.green.shade50,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.fastfood,
                                      color: Colors.green,
                                      size: 30,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          (donation['food_name'] ?? 'Food donation').toString(),
                                          style: const TextStyle(
                                            fontSize: 21,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          'Donation ID: ${(donation['id'] ?? donation['donation_id'] ?? 'N/A').toString()}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.grey.shade600,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            Icon(
                                              completedDonationDetails == requiredDonationDetails.length
                                                  ? Icons.check_circle
                                                  : Icons.info_outline,
                                              size: 14,
                                              color: completedDonationDetails == requiredDonationDetails.length
                                                  ? Colors.green
                                                  : Colors.orange,
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              'Details: $completedDonationDetails/${requiredDonationDetails.length} complete',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: completedDonationDetails == requiredDonationDetails.length
                                                    ? Colors.green.shade700
                                                    : Colors.orange.shade800,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: savedDonationIds.contains(
                                      int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0,
                                    ) ? 'Remove saved donation' : 'Save donation',
                                    icon: Icon(
                                      savedDonationIds.contains(
                                        int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0,
                                      ) ? Icons.bookmark : Icons.bookmark_border,
                                      color: Colors.green,
                                    ),
                                    onPressed: () {
                                      final id = int.tryParse(
                                        (donation['id'] ?? donation['donation_id'] ?? '0').toString(),
                                      ) ?? 0;
                                      if (id == 0) return;
                                      setState(() {
                                        if (!savedDonationIds.add(id)) {
                                          savedDonationIds.remove(id);
                                        }
                                        _persistSavedDonations();
                                      });
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            savedDonationIds.contains(id)
                                                ? 'Donation saved'
                                                : 'Donation removed from saved',
                                          ),
                                          duration: const Duration(seconds: 1),
                                        ),
                                      );
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: () {
                                      final checklistId = int.tryParse(
                                            (donation['id'] ?? donation['donation_id'] ?? '0').toString(),
                                          ) ??
                                          0;
                                      final completed = pickupChecklistState[checklistId]?.length ?? 0;
                                      return 'Pickup checklist: $completed of ${pickupChecklistItems.length} completed';
                                    }(),
                                    icon: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        const Icon(Icons.checklist, color: Colors.teal),
                                        Positioned(
                                          right: -8,
                                          top: -8,
                                          child: Container(
                                            padding: const EdgeInsets.all(3),
                                            decoration: const BoxDecoration(
                                              color: Colors.teal,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Text(
                                              (pickupChecklistState[
                                                        int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0]
                                                      ?.length ??
                                                  0).toString(),
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    onPressed: () => _showPickupChecklist(donation),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: privateDonationNotes.containsKey(
                                      int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0,
                                    ) ? 'Edit private note' : 'Add private note',
                                    icon: Icon(
                                      privateDonationNotes.containsKey(
                                        int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0,
                                      ) ? Icons.sticky_note_2 : Icons.note_add_outlined,
                                      color: Colors.deepPurple,
                                    ),
                                    onPressed: () => _editPrivateDonationNote(donation),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Copy pickup location',
                                    icon: const Icon(Icons.copy_outlined, color: Colors.teal),
                                    onPressed: () {
                                      final location = (donation['location'] ??
                                              donation['address'] ??
                                              donation['restaurant_address'] ??
                                              '')
                                          .toString()
                                          .trim();
                                      if (location.isEmpty) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Pickup location is not available'),
                                          ),
                                        );
                                        return;
                                      }
                                      html.window.navigator.clipboard
                                          ?.writeText(location)
                                          .then((_) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Pickup location copied'),
                                          ),
                                        );
                                      }).catchError((_) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Could not copy pickup location'),
                                          ),
                                        );
                                      });
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Open pickup location in Google Maps',
                                    icon: const Icon(Icons.directions_outlined, color: Colors.blue),
                                    onPressed: () {
                                      final destination = (donation['location'] ??
                                              donation['address'] ??
                                              donation['restaurant_address'] ??
                                              '')
                                          .toString()
                                          .trim();
                                      final latitude = donation['latitude'] ?? donation['lat'];
                                      final longitude = donation['longitude'] ?? donation['lng'];
                                      String query;
                                      if (latitude != null && longitude != null) {
                                        query = '$latitude,$longitude';
                                      } else {
                                        query = destination;
                                      }
                                      if (query.isEmpty) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Pickup location is not available for this donation'),
                                          ),
                                        );
                                        return;
                                      }
                                      final mapsUrl = Uri.https(
                                        'www.google.com',
                                        '/maps/search/',
                                        {'api': '1', 'query': query},
                                      ).toString();
                                      html.window.open(mapsUrl, '_blank');
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Share donation by SMS',
                                    icon: const Icon(Icons.sms_outlined, color: Colors.teal),
                                    onPressed: () {
                                      String smsValue(List<String> keys) {
                                        for (final key in keys) {
                                          final value = donation[key];
                                          if (value != null && value.toString().trim().isNotEmpty) {
                                            return value.toString().trim();
                                          }
                                        }
                                        return 'Not provided';
                                      }

                                      final donationId = smsValue(['id', 'donation_id']);
                                      final message = Uri.encodeComponent([
                                        'Food Rescue donation #$donationId',
                                        'Food: ${smsValue(['food_name', 'food', 'name'])}',
                                        'Quantity: ${smsValue(['quantity'])}',
                                        'Restaurant: ${smsValue(['restaurant_name', 'restaurant'])}',
                                        'Location: ${smsValue(['location', 'address', 'restaurant_address'])}',
                                        'Status: ${smsValue(['status'])}',
                                      ].join('\\n'));
                                      html.window.open('sms:?body=$message', '_self');
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Share donation by email',
                                    icon: const Icon(Icons.email_outlined, color: Colors.blueGrey),
                                    onPressed: () {
                                      String emailValue(List<String> keys) {
                                        for (final key in keys) {
                                          final value = donation[key];
                                          if (value != null && value.toString().trim().isNotEmpty) {
                                            return value.toString().trim();
                                          }
                                        }
                                        return 'Not provided';
                                      }

                                      final donationId = emailValue(['id', 'donation_id']);
                                      final subject = Uri.encodeComponent('Food Rescue donation #$donationId');
                                      final body = Uri.encodeComponent([
                                        'Food Rescue donation details',
                                        'Donation ID: $donationId',
                                        'Food: ${emailValue(['food_name', 'food', 'name'])}',
                                        'Quantity: ${emailValue(['quantity'])}',
                                        'Restaurant: ${emailValue(['restaurant_name', 'restaurant'])}',
                                        'Location: ${emailValue(['location', 'address', 'restaurant_address'])}',
                                        'Status: ${emailValue(['status'])}',
                                        'Pickup starts: ${emailValue(['pickup_start'])}',
                                        'Pickup ends: ${emailValue(['pickup_end'])}',
                                      ].join('\\n'));
                                      html.window.open('mailto:?subject=$subject&body=$body', '_self');
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Download donation details as TXT',
                                    icon: const Icon(Icons.description_outlined, color: Colors.brown),
                                    onPressed: () {
                                      String valueOf(List<String> keys) {
                                        for (final key in keys) {
                                          final value = donation[key];
                                          if (value != null && value.toString().trim().isNotEmpty) {
                                            return value.toString().trim();
                                          }
                                        }
                                        return 'Not provided';
                                      }

                                      final report = [
                                        'FOOD RESCUE - DONATION DETAILS',
                                        'Donation ID: ${valueOf(['id', 'donation_id'])}',
                                        'Food: ${valueOf(['food_name', 'food', 'name'])}',
                                        'Quantity: ${valueOf(['quantity'])}',
                                        'Restaurant: ${valueOf(['restaurant_name', 'restaurant'])}',
                                        'Location: ${valueOf(['location', 'address', 'restaurant_address'])}',
                                        'Status: ${valueOf(['status'])}',
                                        'Pickup starts: ${valueOf(['pickup_start'])}',
                                        'Pickup ends: ${valueOf(['pickup_end'])}',
                                        'Description: ${valueOf(['description'])}',
                                      ].join('\\n');

                                      final blob = html.Blob([report], 'text/plain;charset=utf-8');
                                      final url = html.Url.createObjectUrlFromBlob(blob);
                                      final anchor = html.AnchorElement(href: url)
                                        ..download = 'food_rescue_donation_${valueOf(['id', 'donation_id'])}.txt'
                                        ..click();
                                      html.Url.revokeObjectUrl(url);
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'View donation details',
                                    icon: const Icon(Icons.info_outline, color: Colors.indigo),
                                    onPressed: () {
                                      String fieldText(List<String> keys, {String fallback = 'Not provided'}) {
                                        for (final key in keys) {
                                          final value = donation[key];
                                          if (value != null && value.toString().trim().isNotEmpty) {
                                            return value.toString();
                                          }
                                        }
                                        return fallback;
                                      }

                                      showDialog<void>(
                                        context: context,
                                        builder: (dialogContext) => AlertDialog(
                                          title: Text(
                                            fieldText(['food_name', 'food', 'name'], fallback: 'Donation details'),
                                          ),
                                          content: SingleChildScrollView(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text('Donation ID: ${fieldText(['id', 'donation_id'])}'),
                                                Text('Quantity: ${fieldText(['quantity'])}'),
                                                Text('Restaurant: ${fieldText(['restaurant_name', 'restaurant'])}'),
                                                Text('Location: ${fieldText(['location', 'address', 'restaurant_address'])}'),
                                                Text('Status: ${fieldText(['status'])}'),
                                                Text('Pickup starts: ${fieldText(['pickup_start'])}'),
                                                Text('Pickup ends: ${fieldText(['pickup_end'])}'),
                                                const SizedBox(height: 8),
                                                Text('Description: ${fieldText(['description'])}'),
                                              ],
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(dialogContext),
                                              child: const Text('CLOSE'),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Copy donation ID',
                                    icon: const Icon(Icons.tag, color: Colors.deepPurple),
                                    onPressed: () {
                                      final donationId = (donation['id'] ??
                                              donation['donation_id'] ??
                                              '')
                                          .toString()
                                          .trim();
                                      if (donationId.isEmpty) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Donation ID is not available'),
                                          ),
                                        );
                                        return;
                                      }
                                      html.window.navigator.clipboard
                                          ?.writeText(donationId)
                                          .then((_) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text('Donation ID $donationId copied'),
                                          ),
                                        );
                                      }).catchError((_) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Could not copy donation ID'),
                                          ),
                                        );
                                      });
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Copy donation details',
                                    icon: const Icon(Icons.copy_all_outlined, color: Colors.blueGrey),
                                    onPressed: () {
                                      String detailValue(List<String> keys) {
                                        for (final key in keys) {
                                          final value = donation[key];
                                          if (value != null &&
                                              value.toString().trim().isNotEmpty) {
                                            return value.toString().trim();
                                          }
                                        }
                                        return 'Not provided';
                                      }

                                      final details = [
                                        'Food: ${detailValue(['food_name'])}',
                                        'Donation ID: ${detailValue(['id', 'donation_id'])}',
                                        'Quantity: ${detailValue(['quantity'])}',
                                        'Restaurant: ${detailValue(['restaurant_name', 'restaurant'])}',
                                        'Location: ${detailValue(['location', 'address', 'restaurant_address'])}',
                                        'Status: ${detailValue(['status'])}',
                                        'Pickup starts: ${detailValue(['pickup_start'])}',
                                        'Pickup ends: ${detailValue(['pickup_end'])}',
                                        'Description: ${detailValue(['description'])}',
                                      ].join('\\n');

                                      html.window.navigator.clipboard
                                          ?.writeText(details)
                                          .then((_) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Donation details copied'),
                                          ),
                                        );
                                      }).catchError((_) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Could not copy donation details'),
                                          ),
                                        );
                                      });
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Call restaurant',
                                    icon: const Icon(Icons.call_outlined, color: Colors.green),
                                    onPressed: () {
                                      final phone = (donation['restaurant_phone'] ??
                                              donation['phone'] ??
                                              donation['contact_number'] ??
                                              '')
                                          .toString()
                                          .trim();
                                      if (phone.isEmpty) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Restaurant phone number is not available'),
                                          ),
                                        );
                                        return;
                                      }
                                      final telUrl = Uri(scheme: 'tel', path: phone).toString();
                                      html.window.open(telUrl, '_self');
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Share donation on WhatsApp',
                                    icon: const Icon(Icons.share_outlined, color: Colors.green),
                                    onPressed: () {
                                      final details = [
                                        'Food Rescue Donation',
                                        'Donation ID: ${(donation['id'] ?? donation['donation_id'] ?? 'N/A').toString()}',
                                        'Food: ${(donation['food_name'] ?? 'Not specified').toString()}',
                                        'Quantity: ${(donation['quantity'] ?? 'Not specified').toString()}',
                                        'Restaurant: ${(donation['restaurant_name'] ?? donation['restaurant'] ?? donation['donor_name'] ?? 'Not specified').toString()}',
                                        'Location: ${(donation['location'] ?? donation['address'] ?? 'Not specified').toString()}',
                                        'Pickup starts: ${(donation['pickup_start'] ?? 'Not specified').toString()}',
                                        'Pickup ends: ${(donation['pickup_end'] ?? 'Not specified').toString()}',
                                        'Status: ${(donation['status'] ?? 'Not specified').toString()}',
                                      ].join('\n');
                                      final shareUrl = Uri.https(
                                        'wa.me',
                                        '/',
                                        {'text': details},
                                      ).toString();
                                      html.window.open(shareUrl, '_blank');
                                    },
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    tooltip: 'Copy donation details',
                                    icon: const Icon(Icons.copy_outlined),
                                    onPressed: () async {
                                      final details = [
                                        'Food Rescue Donation',
                                        'Donation ID: ${(donation['id'] ?? donation['donation_id'] ?? 'N/A').toString()}',
                                        'Food: ${(donation['food_name'] ?? 'Not specified').toString()}',
                                        'Quantity: ${(donation['quantity'] ?? 'Not specified').toString()}',
                                        'Restaurant: ${(donation['restaurant_name'] ?? donation['restaurant'] ?? donation['donor_name'] ?? 'Not specified').toString()}',
                                        'Location: ${(donation['location'] ?? donation['address'] ?? 'Not specified').toString()}',
                                        'Pickup starts: ${(donation['pickup_start'] ?? 'Not specified').toString()}',
                                        'Pickup ends: ${(donation['pickup_end'] ?? 'Not specified').toString()}',
                                        'Status: ${(donation['status'] ?? 'Not specified').toString()}',
                                      ].join('\n');
                                      await Clipboard.setData(ClipboardData(text: details));
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('Donation details copied'),
                                          duration: Duration(seconds: 1),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                              if (missingDonationDetails.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Missing: ${missingDonationDetails.join(', ')}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.orange.shade800,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 2,
                                children: [
                                  if (missingDonationDetails.isNotEmpty)
                                    TextButton.icon(
                                      onPressed: () {
                                        html.window.navigator.clipboard
                                            ?.writeText(
                                          'Donation #${donation['id'] ?? donation['donation_id'] ?? 'N/A'} - Missing: ${missingDonationDetails.join(', ')}',
                                        )
                                            .then((_) {
                                          if (!mounted) return;
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content: Text('Missing details copied.'),
                                            ),
                                          );
                                        });
                                      },
                                      icon: const Icon(Icons.copy, size: 16),
                                      label: const Text('Copy missing details'),
                                    ),
                                  TextButton.icon(
                                    onPressed: () {
                                      final summary = [
                                        'Donation #${donation['id'] ?? donation['donation_id'] ?? 'N/A'}',
                                        'Food: ${donation['food_name'] ?? 'N/A'}',
                                        'Quantity: ${donation['quantity'] ?? 'N/A'}',
                                        'Restaurant: ${donation['restaurant_name'] ?? donation['restaurant'] ?? donation['donor_name'] ?? 'N/A'}',
                                        'Location: ${donation['pickup_location'] ?? donation['location'] ?? donation['address'] ?? 'N/A'}',
                                        'Status: ${donation['status'] ?? 'N/A'}',
                                        'Volunteer: ${donation['volunteer_name'] ?? 'Not assigned'}',
                                        'Pickup start: ${donation['pickup_start'] ?? 'N/A'}',
                                        'Pickup end: ${donation['pickup_end'] ?? 'N/A'}',
                                      ].join('\\n');
                                      html.window.navigator.clipboard
                                          ?.writeText(summary)
                                          .then((_) {
                                        if (!mounted) return;
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text('Donation details copied.'),
                                          ),
                                        );
                                      });
                                    },
                                    icon: const Icon(Icons.content_copy, size: 16),
                                    label: const Text('Copy full donation details'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              const Divider(),
                              const SizedBox(height: 10),
                              _pickupWindowProgress(donation),
                              if (pickupChecklistState.containsKey(
                                int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0,
                              )) ...[
                                Padding(
                                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                                  child: Text(
                                    'Pickup checklist: ${pickupChecklistState[int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0]!.length}/${pickupChecklistItems.length} completed',
                                    style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                              if (privateDonationNotes.containsKey(
                                int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0,
                              )) ...[
                                Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.deepPurple.shade50,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Icon(Icons.sticky_note_2_outlined, color: Colors.deepPurple, size: 18),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Private note: ${privateDonationNotes[int.tryParse((donation['id'] ?? donation['donation_id'] ?? '0').toString()) ?? 0]}',
                                          style: const TextStyle(color: Colors.deepPurple),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              _donationDetail(
                                Icons.inventory_2_outlined,
                                'Quantity',
                                (donation['quantity'] ?? 'Not specified').toString(),
                              ),
                              const SizedBox(height: 12),
                              _donationDetail(
                                Icons.description_outlined,
                                'Description',
                                (donation['description'] ?? 'No description').toString(),
                              ),
                              const SizedBox(height: 12),
                              _donationDetail(
                                Icons.access_time,
                                'Pickup starts',
                                (donation['pickup_start'] ?? 'Not specified').toString(),
                              ),
                              const SizedBox(height: 12),
                              _donationDetail(
                                Icons.access_time_filled,
                                'Pickup ends',
                                (donation['pickup_end'] ?? 'Not specified').toString(),
                              ),
                              Builder(
                                builder: (context) {
                                  final status =
                                      (donation['status'] ?? 'Available').toString().toLowerCase();
                                  final pickupEnd = DateTime.tryParse(
                                    (donation['pickup_end'] ?? '').toString().trim(),
                                  );

                                  if (status != 'available' || pickupEnd == null) {
                                    return const SizedBox.shrink();
                                  }

                                  final remaining = pickupEnd.difference(DateTime.now());
                                  final isUrgent = remaining.inMinutes <= 60;
                                  final countdownColor = remaining.isNegative
                                      ? Colors.red
                                      : isUrgent
                                          ? Colors.deepOrange
                                          : Colors.green;

                                  String countdownText;
                                  if (remaining.isNegative) {
                                    countdownText = 'Pickup window has ended';
                                  } else if (remaining.inDays > 0) {
                                    countdownText =
                                        '${remaining.inDays}d ${remaining.inHours.remainder(24)}h remaining';
                                  } else if (remaining.inHours > 0) {
                                    countdownText =
                                        '${remaining.inHours}h ${remaining.inMinutes.remainder(60)}m remaining';
                                  } else {
                                    countdownText = '${remaining.inMinutes}m remaining';
                                  }

                                  return Container(
                                    width: double.infinity,
                                    margin: const EdgeInsets.only(top: 12),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: countdownColor.withValues(alpha: 0.10),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: countdownColor.withValues(alpha: 0.35),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(Icons.hourglass_bottom, color: countdownColor),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            'Expiry countdown: $countdownText',
                                            style: TextStyle(
                                              color: countdownColor,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(height: 16),
                              Builder(
                                builder: (context) {
                                  final displayStatus =
                                      (donation['status'] ?? 'Available').toString();
                                  final normalizedStatus = displayStatus.toLowerCase();
                                  final statusColor = normalizedStatus == 'expired'
                                      ? Colors.red
                                      : normalizedStatus == 'completed'
                                          ? Colors.teal
                                          : normalizedStatus == 'claimed'
                                              ? Colors.orange
                                              : Colors.green;

                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: statusColor.withValues(alpha: 0.10),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.circle, size: 10, color: statusColor),
                                        const SizedBox(width: 8),
                                        Text(
                                          'Status: $displayStatus',
                                          style: TextStyle(
                                            color: statusColor,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                              if ((donation['volunteer_name'] ?? '').toString().trim().isNotEmpty) ...[
                                const SizedBox(height: 10),
                                _donationDetail(
                                  Icons.person_outline,
                                  'Claimed by',
                                  donation['volunteer_name'].toString(),
                                ),
                              ],
                              const SizedBox(height: 14),
                              SizedBox(
                                width: double.infinity,
                                child: Builder(
                                  builder: (context) {
                                    final status = (donation['status'] ?? 'Available')
                                        .toString()
                                        .toLowerCase();

                                    final isVolunteer =
                                        widget.userRole.toLowerCase() == 'volunteer';

                                    if (status == 'available') {
                                      if (!isVolunteer) {
                                        return OutlinedButton.icon(
                                          onPressed: null,
                                          icon: Icon(Icons.visibility_outlined),
                                          label: Text('AVAILABLE FOR PICKUP'),
                                        );
                                      }
                                      return ElevatedButton.icon(
                                        onPressed: () => claimDonation(donation),
                                        icon: const Icon(Icons.local_shipping),
                                        label: const Text('CLAIM PICKUP'),
                                      );
                                    }

                                    if (status == 'claimed') {
                                      if (!isVolunteer) {
                                        return OutlinedButton.icon(
                                          onPressed: null,
                                          icon: Icon(Icons.pending_actions),
                                          label: Text('PICKUP IN PROGRESS'),
                                        );
                                      }
                                      return Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          ElevatedButton.icon(
                                            onPressed: () => completeDonation(donation),
                                            icon: const Icon(Icons.check_circle_outline),
                                            label: const Text('MARK PICKUP COMPLETED'),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: Colors.green.shade700,
                                              foregroundColor: Colors.white,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          OutlinedButton.icon(
                                            onPressed: () => cancelDonationClaim(donation),
                                            icon: const Icon(Icons.cancel_outlined),
                                            label: const Text('CANCEL PICKUP CLAIM'),
                                            style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                                          ),
                                          const SizedBox(height: 8),
                                          _liveLocationControl(donation),
                                        ],
                                      );
                                    }

                                    if (status == 'completed') {
                                      return Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          ElevatedButton.icon(
                                            onPressed: null,
                                            icon: const Icon(Icons.check_circle),
                                            label: const Text('PICKUP COMPLETED'),
                                          ),
                                          if (isVolunteer) ...[
                                            const SizedBox(height: 8),
                                            OutlinedButton.icon(
                                              onPressed: () => submitDonationFeedback(donation),
                                              icon: const Icon(Icons.star_outline),
                                              label: const Text('RATE PICKUP'),
                                            ),
                                          ],
                                        ],
                                      );
                                    }

                                    return ElevatedButton.icon(
                                      onPressed: null,
                                      icon: const Icon(Icons.local_shipping),
                                      label: Text('STATUS: ${status.toUpperCase()}'),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}


// =====================================================
// UNREAD NOTIFICATION BADGE
// =====================================================

class UnreadNotificationIcon extends StatefulWidget {
  const UnreadNotificationIcon({super.key});

  @override
  State<UnreadNotificationIcon> createState() =>
      _UnreadNotificationIconState();
}

class _UnreadNotificationIconState extends State<UnreadNotificationIcon> {
  final String apiUrl = 'http://127.0.0.1:8000';
  int unreadCount = 0;
  Timer? refreshTimer;

 @override
  void initState() {
    super.initState();
    loadUnreadCount();
    refreshTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => loadUnreadCount(),
    );
  }

  Future<void> loadUnreadCount() async {
    try {
      final response = await http.get(
        Uri.parse('$apiUrl/notifications/unread-count'),
      );
      if (!mounted || response.statusCode != 200) return;

      final decoded = jsonDecode(response.body);
      int? count;
      if (decoded is int) {
        count = decoded;
      } else if (decoded is Map) {
        for (final key in ['unread_count', 'count', 'unread']) {
          final value = decoded[key];
          if (value is int) {
            count = value;
            break;
          }
          if (value != null) {
            count = int.tryParse(value.toString());
            if (count != null) break;
          }
        }
      }

      if (count != null && mounted && count != unreadCount) {
        setState(() => unreadCount = count!);
      }
    } catch (_) {
      // Keep the app usable if the endpoint is temporarily unavailable.
    }
  }

  @override
  void dispose() {
    refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Icon(Icons.notifications),
        if (unreadCount > 0)
          Positioned(
            right: -8,
            top: -7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
              decoration: const BoxDecoration(
                color: Colors.red,
                shape: BoxShape.circle,
              ),
              child: Text(
                unreadCount > 99 ? '99+' : '$unreadCount',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }
}


// =====================================================
// NOTIFICATIONS SCREEN
// =====================================================

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';

  bool isLoading = true;
  bool isMarkingAllRead = false;
  String? errorMessage;
  List<dynamic> notifications = [];
  int unreadCount = 0;
  Timer? refreshTimer;

  // Notification filters.
  String selectedNotificationFilter = 'All';

  List<dynamic> get filteredNotifications {
    return notifications.where((notification) {
      if (notification is! Map) return false;
      final type = (notification['notification_type'] ?? 'general')
          .toString().toLowerCase();
      final title = (notification['title'] ?? '').toString().toLowerCase();
      final isUnread = _isUnread(notification);
      switch (selectedNotificationFilter) {
        case 'New Donations':
          return type == 'new_donation' || title.contains('new food donation');
        case 'Expiring Soon':
          return type == 'expiring_soon';
        case 'Claimed':
          return type == 'claimed' || title.contains('claimed');
        case 'Completed':
          return type == 'completed' || title.contains('completed');
        case 'Unread':
          return isUnread;
        default:
          return true;
      }
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    loadNotifications();

    // Refresh notifications automatically every 15 seconds.
    refreshTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => loadNotifications(showLoading: false),
    );
  }

  @override
  void dispose() {
    refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> loadNotifications({bool showLoading = true}) async {
    if (mounted) {
      setState(() {
        if (showLoading) isLoading = true;
        errorMessage = null;
      });
    }

    try {
      final responses = await Future.wait([
        http.get(Uri.parse('$apiUrl/notifications')),
        http.get(Uri.parse('$apiUrl/notifications/unread-count')),
      ]);

      if (!mounted) return;

      final notificationResponse = responses[0];
      final countResponse = responses[1];

      if (notificationResponse.statusCode != 200) {
        setState(() {
          isLoading = false;
          errorMessage =
              'Could not load notifications (HTTP ${notificationResponse.statusCode}).';
        });
        return;
      }

      final decodedNotifications = jsonDecode(notificationResponse.body);
      final decodedCount = countResponse.statusCode == 200
          ? jsonDecode(countResponse.body)
          : null;

      setState(() {
        notifications =
            decodedNotifications is List ? decodedNotifications : [];
        unreadCount = _extractUnreadCount(decodedCount, notifications);
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage =
            'Could not connect to FastAPI. Make sure the backend is running.';
      });
    }
  }

  int _extractUnreadCount(dynamic response, List<dynamic> items) {
    if (response is int) return response;
    if (response is Map) {
      for (final key in ['unread_count', 'count', 'unread']) {
        final value = response[key];
        if (value is int) return value;
        if (value != null) {
          final parsed = int.tryParse(value.toString());
          if (parsed != null) return parsed;
        }
      }
    }
    return items.where((item) {
      final readValue = item is Map ? item['is_read'] : null;
      return readValue == false || readValue == 0 || readValue.toString() == '0';
    }).length;
  }

  bool _isUnread(dynamic item) {
    if (item is! Map) return false;
    final value = item['is_read'];
    return value == false || value == 0 || value.toString() == '0';
  }

  Future<void> markAsRead(dynamic notification) async {
    final id = notification is Map ? notification['id'] : null;
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Notification ID not found.')),
      );
      return;
    }

    try {
      final response = await http.post(
        Uri.parse('$apiUrl/notifications/$id/read'),
      );

      if (!mounted) return;

      if (response.statusCode == 200) {
        await loadNotifications();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Notification marked as read.')),
        );
      } else {
        String message = 'Could not mark notification as read.';
        try {
          final body = jsonDecode(response.body);
          if (body is Map && body['detail'] != null) {
            message = body['detail'].toString();
          }
        } catch (_) {}
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not connect to FastAPI: $e')),
      );
    }
  }

  Future<void> markAllAsRead() async {
    setState(() => isMarkingAllRead = true);
    try {
      final response = await http.post(
        Uri.parse('$apiUrl/notifications/read-all'),
      );

      if (!mounted) return;

      if (response.statusCode == 200) {
        await loadNotifications();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All notifications marked as read.')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not mark all as read (HTTP ${response.statusCode}).',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not connect to FastAPI: $e')),
      );
    } finally {
      if (mounted) setState(() => isMarkingAllRead = false);
    }
  }

  IconData _iconForType(String type) {
    switch (type.toLowerCase()) {
      case 'new_donation':
        return Icons.fastfood;
      case 'claimed':
        return Icons.local_shipping;
      case 'completed':
        return Icons.check_circle;
      case 'expired':
        return Icons.timer_off;
      default:
        return Icons.notifications;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (unreadCount > 0)
            TextButton(
              onPressed: isMarkingAllRead ? null : markAllAsRead,
              child: isMarkingAllRead
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Mark all read'),
            ),
          IconButton(
            tooltip: 'Refresh notifications',
            onPressed: loadNotifications,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            color: Colors.red, size: 48),
                        const SizedBox(height: 12),
                        Text(errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: loadNotifications,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try Again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: loadNotifications,
                  child: notifications.isEmpty
                      ? ListView(
                          children: const [
                            SizedBox(height: 180),
                            Icon(Icons.notifications_none,
                                size: 64, color: Colors.grey),
                            SizedBox(height: 12),
                            Center(
                              child: Text(
                                'No notifications yet.',
                                style: TextStyle(fontSize: 18),
                              ),
                            ),
                          ],
                        )
                      : ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            Card(
                              child: ListTile(
                                leading: const Icon(
                                  Icons.mark_email_unread,
                                  color: Colors.green,
                                ),
                                title: Text('$unreadCount unread notification(s)'),
                                subtitle: const Text(
                                  'Pull down to refresh the notification list.',
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Filter notifications',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: ['All', 'New Donations', 'Expiring Soon', 'Claimed', 'Completed', 'Unread']
                                  .map((filter) => FilterChip(
                                        label: Text(filter),
                                        selected: selectedNotificationFilter == filter,
                                        onSelected: (_) {
                                          setState(() => selectedNotificationFilter = filter);
                                        },
                                      ))
                                  .toList(),
                            ),
                            const SizedBox(height: 8),
                            if (filteredNotifications.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: Center(
                                  child: Text('No notifications match this filter.', textAlign: TextAlign.center),
                                ),
                              ),
                            ...filteredNotifications.map((notification) {
                              final item = notification is Map
                                  ? notification
                                  : <dynamic, dynamic>{};
                              final isUnread = _isUnread(item);
                              final type =
                                  (item['notification_type'] ?? 'general')
                                      .toString();
                              final title =
                                  (item['title'] ?? 'Notification').toString();
                              final message =
                                  (item['message'] ?? '').toString();
                              final donationId = item['donation_id'];
                              final createdAt =
                                  (item['created_at'] ?? '').toString();

                              return Card(
                                margin: const EdgeInsets.only(bottom: 12),
                                color: isUnread
                                    ? Colors.green.withValues(alpha: 0.08)
                                    : null,
                                child: ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: isUnread
                                        ? Colors.green.shade100
                                        : Colors.grey.shade200,
                                    child: Icon(
                                      _iconForType(type),
                                      color: isUnread
                                          ? Colors.green.shade800
                                          : Colors.grey.shade700,
                                    ),
                                  ),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          title,
                                          style: TextStyle(
                                            fontWeight: isUnread
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                      if (isUnread)
                                        Container(
                                          width: 9,
                                          height: 9,
                                          decoration: const BoxDecoration(
                                            color: Colors.green,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                    ],
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(message),
                                        if (donationId != null) ...[
                                          const SizedBox(height: 4),
                                          Text('Donation ID: $donationId'),
                                        ],
                                        if (createdAt.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            createdAt,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  trailing: isUnread
                                      ? IconButton(
                                          tooltip: 'Mark as read',
                                          icon: const Icon(
                                            Icons.mark_email_read,
                                            color: Colors.green,
                                          ),
                                          onPressed: () => markAsRead(item),
                                        )
                                      : const Icon(
                                          Icons.check_circle,
                                          color: Colors.grey,
                                        ),
                                  isThreeLine: true,
                                ),
                              );
                            }),
                          ],
                        ),
                ),
    );
  }
}


// =====================================================
// MY DONATIONS SCREEN
// =====================================================

class MyDonationsScreen extends StatefulWidget {
  final String accessToken;
  const MyDonationsScreen({super.key, required this.accessToken});

  @override
  State<MyDonationsScreen> createState() => _MyDonationsScreenState();
}

class _MyDonationsScreenState extends State<MyDonationsScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';

  bool isLoading = true;
  bool _isFetchingDonations = false;
  Timer? liveRefreshTimer;
  String? errorMessage;
  List<dynamic> donations = [];

  @override
  void initState() {
    super.initState();
    loadDonations();

    // Restaurant sees claims and completion updates without manual refresh.
    liveRefreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => loadDonations(showLoading: false, silent: true),
    );
  }

  @override
  void dispose() {
    liveRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> loadDonations({
    bool showLoading = false,
    bool silent = false,
  }) async {
    if (_isFetchingDonations) return;
    _isFetchingDonations = true;

    if (showLoading && mounted) {
      setState(() {
        isLoading = true;
        errorMessage = null;
      });
    }

    try {
      final response = await http.get(
        Uri.parse('$apiUrl/donations'),
      );

      if (!mounted) return;

      if (response.statusCode == 200) {
        final result = jsonDecode(response.body);
        final latestDonations = result is List ? result : <dynamic>[];
        latestDonations.sort((a, b) {
          final idA = int.tryParse(
                (a['id'] ?? a['donation_id'] ?? '0').toString(),
              ) ??
              0;
          final idB = int.tryParse(
                (b['id'] ?? b['donation_id'] ?? '0').toString(),
              ) ??
              0;
          return idB.compareTo(idA);
        });
        // Only the restaurant that created a donation can retrieve its PIN.
        for (final item in latestDonations) {
          if ((item['status'] ?? '').toString().toLowerCase() == 'claimed') {
            final id = item['id'] ?? item['donation_id'];
            if (id != null) {
              try {
                final pinResponse = await http.get(
                  Uri.parse('$apiUrl/donations/$id/pickup-pin'),
                  headers: {'Authorization': 'Bearer ${widget.accessToken}'},
                );
                if (pinResponse.statusCode == 200) {
                  final pinData = jsonDecode(pinResponse.body);
                  item['pickup_pin'] = pinData['pickup_pin'];
                  item.remove('pickup_pin_error');
                } else {
                  item['pickup_pin_error'] =
                      'PIN request failed: ${pinResponse.statusCode} - ${pinResponse.body}';
                }
              } catch (error) {
                item['pickup_pin_error'] = 'Could not load pickup PIN: $error';
              }
            }
          }
        }
        setState(() {
          donations = latestDonations;
          isLoading = false;
          errorMessage = null;
        });
      } else {
        setState(() {
          isLoading = false;
          if (!silent) errorMessage = 'Server error: ${response.statusCode}';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        if (!silent) {
          errorMessage =
              'Could not connect to the server. Make sure FastAPI is running.';
        }
      });
    } finally {
      _isFetchingDonations = false;
    }
  }

  Future<void> editDonation(Map donation) async {
    final id = donation['id'] ?? donation['donation_id'];
    final foodController = TextEditingController(
      text: (donation['food_name'] ?? '').toString(),
    );
    final quantityController = TextEditingController(
      text: (donation['quantity'] ?? '').toString(),
    );
    final descriptionController = TextEditingController(
      text: (donation['description'] ?? '').toString(),
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit Donation'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: foodController,
                decoration: const InputDecoration(labelText: 'Food name'),
              ),
              TextField(
                controller: quantityController,
                decoration: const InputDecoration(labelText: 'Quantity'),
              ),
              TextField(
                controller: descriptionController,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save Changes'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      foodController.dispose();
      quantityController.dispose();
      descriptionController.dispose();
      return;
    }
    if (foodController.text.trim().length < 2 ||
        quantityController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid food name and quantity.')),
      );
      foodController.dispose();
      quantityController.dispose();
      descriptionController.dispose();
      return;
    }

    try {
      final response = await http.put(
        Uri.parse('$apiUrl/donations/$id'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.accessToken}',
        },
        body: jsonEncode({
          'food_name': foodController.text.trim(),
          'quantity': quantityController.text.trim(),
          'description': descriptionController.text.trim(),
        }),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Donation updated successfully.')),
        );
        await loadDonations(showLoading: true);
      } else {
        final data = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['detail']?.toString() ?? 'Update failed.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update donation: $error')),
        );
      }
    } finally {
      foodController.dispose();
      quantityController.dispose();
      descriptionController.dispose();
    }
  }

  int get totalDonations => donations.length;
  int get completedDonations => donations.where((d) =>
      (d['status'] ?? '').toString().toLowerCase() == 'completed').length;
  int get availableDonations => donations.where((d) =>
      (d['status'] ?? '').toString().toLowerCase() == 'available').length;
  int get expiredDonations => donations.where((d) =>
      (d['status'] ?? '').toString().toLowerCase() == 'expired').length;

  String _donationCsvCell(dynamic value) {
    final text = (value ?? '').toString();
    return '"${text.replaceAll('"', '""')}"';
  }

  void exportMyDonationsToCsv() {
    if (donations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('There are no donations to export.')),
      );
      return;
    }

    final rows = <List<dynamic>>[
      [
        'Donation ID', 'Food Name', 'Quantity', 'Description', 'Status',
        'Claimed By', 'Pickup Start', 'Pickup End'
      ],
      ...donations.map((item) {
        final donation = item is Map ? item : <dynamic, dynamic>{};
        return <dynamic>[
          donation['id'] ?? donation['donation_id'] ?? '',
          donation['food_name'] ?? '',
          donation['quantity'] ?? '',
          donation['description'] ?? '',
          donation['status'] ?? '',
          donation['volunteer_name'] ?? '',
          donation['pickup_start'] ?? '',
          donation['pickup_end'] ?? '',
        ];
      }),
    ];

    final csv = rows
        .map((row) => row.map(_donationCsvCell).join(','))
        .join('\r\n');
    final bytes = utf8.encode('\uFEFF$csv');
    final blob = html.Blob([bytes], 'text/csv;charset=utf-8;');
    final url = html.Url.createObjectUrlFromBlob(blob);
    html.AnchorElement(href: url)
      ..setAttribute('download', 'my_food_rescue_donations.csv')
      ..click();
    html.Url.revokeObjectUrl(url);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Your donations were exported as CSV.')),
    );
  }

  Widget _buildImpactSummary() {
    Widget metric(String label, int value, IconData icon, Color color) {
      return Expanded(
        child: Column(
          children: [
            Icon(icon, color: color, size: 23),
            const SizedBox(height: 5),
            Text('$value', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
          ],
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Your Donation Impact', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: 14),
          Row(children: [
            metric('Total', totalDonations, Icons.volunteer_activism, Colors.green),
            metric('Available', availableDonations, Icons.inventory_2, Colors.blue),
            metric('Completed', completedDonations, Icons.check_circle, Colors.green),
            metric('Expired', expiredDonations, Icons.hourglass_disabled, Colors.orange),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Donations'),
        actions: [
          IconButton(
            tooltip: 'Export my donations to CSV',
            icon: const Icon(Icons.download),
            onPressed: isLoading ? null : exportMyDonationsToCsv,
          ),
          IconButton(
            tooltip: 'Refresh donation status',
            icon: const Icon(Icons.refresh),
            onPressed: () => loadDonations(showLoading: true),
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          size: 48,
                          color: Colors.red,
                        ),
                        const SizedBox(height: 12),
                        Text(errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: loadDonations,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try Again'),
                        ),
                      ],
                    ),
                  ),
                )
              : donations.isEmpty
                  ? const Center(
                      child: Text(
                        'No donations have been posted yet.',
                        style: TextStyle(fontSize: 18),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: loadDonations,
                      child: ListView(
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          _buildImpactSummary(),
                          ...donations.map((donation) {
                          return Card(
                            margin: const EdgeInsets.only(bottom: 12),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.fastfood,
                                        color: Colors.green,
                                        size: 28,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          (donation['food_name'] ??
                                                  'Food donation')
                                              .toString(),
                                          style: const TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'Donation ID: ${(donation['id'] ?? donation['donation_id'] ?? 'N/A').toString()}',
                                  ),
                                  Text(
                                    'Quantity: ${(donation['quantity'] ?? '').toString()}',
                                  ),
                                  Text(
                                    'Description: ${(donation['description'] ?? '').toString()}',
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Pickup starts: ${(donation['pickup_start'] ?? '').toString()}',
                                  ),
                                  Text(
                                    'Pickup ends: ${(donation['pickup_end'] ?? '').toString()}',
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Status: ${(donation['status'] ?? 'Available').toString()}',
                                  ),
                                  if ((donation['status'] ?? '').toString().toLowerCase() == 'available')
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton.icon(
                                        onPressed: () => editDonation(donation),
                                        icon: const Icon(Icons.edit),
                                        label: const Text('Edit Donation'),
                                      ),
                                    ),
                                  if ((donation['volunteer_name'] ?? '').toString().trim().isNotEmpty)
                                    Text('Claimed by: ${donation['volunteer_name']}'),
                                  if ((donation['status'] ?? '').toString().toLowerCase() == 'claimed' &&
                                      (donation['pickup_pin'] ?? '').toString().isEmpty)
                                    Container(
                                      width: double.infinity,
                                      margin: const EdgeInsets.only(top: 10),
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: Colors.orange.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        (donation['pickup_pin_error'] ??
                                            'Pickup PIN has not loaded yet. Check that you are logged in with the restaurant account that created this donation.')
                                            .toString(),
                                        style: TextStyle(color: Colors.orange.shade900),
                                      ),
                                    ),
                                  if ((donation['pickup_pin'] ?? '').toString().isNotEmpty)
                                    Container(
                                      width: double.infinity,
                                      margin: const EdgeInsets.only(top: 10),
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: Colors.green.withValues(alpha: 0.10),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Column(
                                        children: [
                                          const Text(
                                            'PICKUP VERIFICATION QR CODE',
                                            style: TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.green,
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          QrImageView(
                                            data: 'FOODRESCUE:${donation['id'] ?? donation['donation_id']}:${donation['pickup_pin']}',
                                            version: QrVersions.auto,
                                            size: 190,
                                            backgroundColor: Colors.white,
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            'Donation ID: ${donation['id'] ?? donation['donation_id']}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          const Text(
                                            'Show this QR code to the assigned volunteer.',
                                            textAlign: TextAlign.center,
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        }),
                        ],
                      ),
                    ),
    );
  }
}

// =====================================================
// DONATION REPORTS SCREEN
// =====================================================

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';

  bool isLoading = true;
  String? errorMessage;
  Map<String, dynamic> summary = {};
  List<dynamic> history = [];

  @override
  void initState() {
    super.initState();
    loadReports();
  }

  Future<void> loadReports() async {
    if (mounted) {
      setState(() {
        isLoading = true;
        errorMessage = null;
      });
    }

    try {
      final response = await http.get(Uri.parse('$apiUrl/reports'));
      if (!mounted) return;

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          final summaryData = decoded['summary'];
          final historyData = decoded['history'];
          setState(() {
            summary = summaryData is Map
                ? Map<String, dynamic>.from(summaryData)
                : <String, dynamic>{};
            history = historyData is List ? historyData : [];
            isLoading = false;
          });
        } else {
          setState(() {
            isLoading = false;
            errorMessage = 'The server returned an unexpected report format.';
          });
        }
      } else {
        String message = 'Could not load reports (HTTP ${response.statusCode}).';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map && decoded['detail'] != null) {
            message = decoded['detail'].toString();
          }
        } catch (_) {}
        setState(() {
          isLoading = false;
          errorMessage = message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage =
            'Could not connect to FastAPI. Make sure the backend is running.';
      });
    }
  }

  int _count(String key) {
    final value = summary[key];
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _csvCell(dynamic value) {
    final text = (value ?? '').toString();
    // CSV escapes quotes by doubling them; quote every cell for safety.
    return '"${text.replaceAll('"', '""')}"';
  }

  void exportReportsToCsv() {
    if (history.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('There is no donation history to export.')),
      );
      return;
    }

    final rows = <List<dynamic>>[
      ['Donation ID', 'Food Name', 'Quantity', 'Description', 'Status',
        'Claimed By', 'Pickup Start', 'Pickup End'],
      ...history.map((item) {
        final donation = item is Map ? item : <dynamic, dynamic>{};
        return <dynamic>[
          donation['id'] ?? donation['donation_id'] ?? '',
          donation['food_name'] ?? '',
          donation['quantity'] ?? '',
          donation['description'] ?? '',
          donation['status'] ?? '',
          donation['volunteer_name'] ?? '',
          donation['pickup_start'] ?? '',
          donation['pickup_end'] ?? '',
        ];
      }),
    ];

    final csv = rows.map((row) => row.map(_csvCell).join(',')).join('\r\n');
    final bytes = utf8.encode('\uFEFF$csv');
    final blob = html.Blob([bytes], 'text/csv;charset=utf-8;');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: url)
      ..setAttribute('download', 'food_donation_report.csv')
      ..click();
    html.Url.revokeObjectUrl(url);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Donation report exported as CSV.')),
    );
  }

  Widget _reportTile(String label, int count, Color color, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: color.withValues(alpha: 0.12),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, style: const TextStyle(fontSize: 15)),
            ),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _count('total');
    final completed = _count('completed');
    final completionRate = summary['completion_rate']?.toString() ?? '0';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Donation Reports'),
        actions: [
          IconButton(
            tooltip: 'Export report to CSV',
            onPressed: isLoading || errorMessage != null
                ? null
                : exportReportsToCsv,
            icon: const Icon(Icons.download),
          ),
          IconButton(
            tooltip: 'Refresh reports',
            onPressed: isLoading ? null : loadReports,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 48, color: Colors.red),
                        const SizedBox(height: 12),
                        Text(errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: loadReports,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try Again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: loadReports,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'Donation Summary',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text('Total donations recorded: $total'),
                      const SizedBox(height: 12),
                      _reportTile('Available', _count('available'),
                          Colors.green, Icons.restaurant),
                      _reportTile('Claimed', _count('claimed'),
                          Colors.orange, Icons.local_shipping),
                      _reportTile('Completed', completed,
                          Colors.teal, Icons.check_circle),
                      _reportTile('Expired', _count('expired'),
                          Colors.red, Icons.timer_off),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Completion Rate',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '$completionRate%',
                                style: const TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.teal,
                                ),
                              ),
                              const SizedBox(height: 8),
                              LinearProgressIndicator(
                                value: total == 0
                                    ? 0
                                    : (completed / total).clamp(0.0, 1.0),
                                minHeight: 8,
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Donation History',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (history.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text('No donation history available yet.'),
                        )
                      else
                        ...history.map((item) {
                          final donation = item is Map
                              ? item
                              : <dynamic, dynamic>{};
                          final foodName =
                              (donation['food_name'] ?? 'Food donation')
                                  .toString();
                          final status =
                              (donation['status'] ?? 'Unknown').toString();
                          final volunteer =
                              (donation['volunteer_name'] ?? '').toString();
                          final id = donation['id'] ?? 'N/A';
                          final quantity =
                              (donation['quantity'] ?? '').toString();
                          final normalizedStatus = status.toLowerCase();
                          final statusColor = normalizedStatus == 'completed'
                              ? Colors.teal
                              : normalizedStatus == 'claimed'
                                  ? Colors.orange
                                  : normalizedStatus == 'expired'
                                      ? Colors.red
                                      : Colors.green;

                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              leading: const Icon(
                                Icons.fastfood,
                                color: Colors.green,
                              ),
                              title: Text(
                                foodName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 5),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Donation ID: $id'),
                                    if (quantity.isNotEmpty)
                                      Text('Quantity: $quantity'),
                                    if (volunteer.trim().isNotEmpty)
                                      Text('Claimed by: $volunteer'),
                                    Text(
                                      'Status: $status',
                                      style: TextStyle(
                                        color: statusColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              isThreeLine: true,
                            ),
                          );
                        }),
                    ],
                  ),
                ),
    );
  }
}



// =====================================================
// ADMIN ACTIVITY LOG SCREEN
// =====================================================

class AdminActivityLogScreen extends StatefulWidget {
  final String adminToken;
  const AdminActivityLogScreen({super.key, required this.adminToken});

  @override
  State<AdminActivityLogScreen> createState() => _AdminActivityLogScreenState();
}

class _AdminActivityLogScreenState extends State<AdminActivityLogScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';
  bool isLoading = true;
  String? errorMessage;
  List<dynamic> activities = [];

  @override
  void initState() {
    super.initState();
    loadActivities();
  }

  Future<void> loadActivities() async {
    setState(() { isLoading = true; errorMessage = null; });
    try {
      final response = await http.get(
        Uri.parse('$apiUrl/admin/activity-logs'),
        headers: {'Authorization': 'Bearer ${widget.adminToken}'},
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (!mounted) return;
        setState(() { activities = data['activities'] ?? []; isLoading = false; });
      } else {
        throw Exception('Server returned ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { errorMessage = e.toString(); isLoading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Activity Log'),
        actions: [IconButton(onPressed: loadActivities, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(errorMessage!, textAlign: TextAlign.center)))
              : activities.isEmpty
                  ? const Center(child: Text('No admin activity recorded yet.'))
                  : RefreshIndicator(
                      onRefresh: loadActivities,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: activities.length,
                        itemBuilder: (context, index) {
                          final item = activities[index] as Map;
                          final dateText = (item['created_at'] ?? '').toString().replaceFirst('T', ' ');
                          return Card(
                            child: ListTile(
                              leading: const CircleAvatar(child: Icon(Icons.history)),
                              title: Text((item['action'] ?? 'Activity').toString(), style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text('${item['details'] ?? ''}\n$dateText'),
                              isThreeLine: true,
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}


// =====================================================
// ADMIN FEEDBACK AND RATINGS SCREEN
// =====================================================

class AdminFeedbackScreen extends StatefulWidget {
  final String adminToken;
  const AdminFeedbackScreen({super.key, required this.adminToken});

  @override
  State<AdminFeedbackScreen> createState() => _AdminFeedbackScreenState();
}

class _AdminFeedbackScreenState extends State<AdminFeedbackScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';
  bool isLoading = true;
  String? errorMessage;
  List<dynamic> feedback = [];

  @override
  void initState() {
    super.initState();
    loadFeedback();
  }

  Future<void> loadFeedback() async {
    setState(() { isLoading = true; errorMessage = null; });
    try {
      final response = await http.get(
        Uri.parse('$apiUrl/admin/feedback'),
        headers: {'Authorization': 'Bearer ${widget.adminToken}'},
      );
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() { feedback = data['feedback'] ?? []; isLoading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { errorMessage = e.toString(); isLoading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Feedback & Ratings'),
        actions: [IconButton(onPressed: loadFeedback, icon: const Icon(Icons.refresh))],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(child: Text(errorMessage!, textAlign: TextAlign.center))
              : feedback.isEmpty
                  ? const Center(child: Text('No feedback received yet.'))
                  : RefreshIndicator(
                      onRefresh: loadFeedback,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: feedback.length,
                        itemBuilder: (context, index) {
                          final item = feedback[index] as Map;
                          final rating = int.tryParse((item['rating'] ?? 0).toString()) ?? 0;
                          final date = (item['created_at'] ?? '').toString().replaceFirst('T', ' ');
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(child: Text('$rating/5')),
                              title: Text((item['food_name'] ?? 'Donation #${item['donation_id']}').toString()),
                              subtitle: Text('Volunteer: ${item['volunteer_name'] ?? 'Unknown'}\n${'★' * rating}${'☆' * (5 - rating)}\n${item['comment'] ?? ''}\n$date'),
                              isThreeLine: true,
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}


class AdminAnalyticsScreen extends StatefulWidget {
  final String adminToken;
  const AdminAnalyticsScreen({super.key, required this.adminToken});

  @override
  State<AdminAnalyticsScreen> createState() => _AdminAnalyticsScreenState();
}

class _AdminAnalyticsScreenState extends State<AdminAnalyticsScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';
  bool isLoading = true;
  String? errorMessage;
  Map<String, dynamic> data = {};

  @override
  void initState() {
    super.initState();
    loadAnalytics();
  }

  Future<void> loadAnalytics() async {
    setState(() { isLoading = true; errorMessage = null; });
    try {
      final response = await http.get(
        Uri.parse('$apiUrl/admin/analytics'),
        headers: {'Authorization': 'Bearer ${widget.adminToken}'},
      );
      if (response.statusCode != 200) {
        throw Exception('Could not load analytics (${response.statusCode}): ${response.body}');
      }
      final decoded = jsonDecode(response.body);
      if (!mounted) return;
      setState(() { data = Map<String, dynamic>.from(decoded); isLoading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { errorMessage = e.toString(); isLoading = false; });
    }
  }

  Widget metric(String title, dynamic value, IconData icon, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          CircleAvatar(backgroundColor: color.withOpacity(0.12), child: Icon(icon, color: color)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$value', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            Text(title),
          ])),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = Map<String, dynamic>.from(data['summary'] ?? {});
    final users = Map<String, dynamic>.from(data['users'] ?? {});
    final monthly = List<dynamic>.from(data['monthly'] ?? []);
    final maxCount = monthly.fold<int>(1, (m, item) {
      final count = int.tryParse('${item['donations']}') ?? 0;
      return count > m ? count : m;
    });
    return Scaffold(
      appBar: AppBar(title: const Text('Donation Analytics'), actions: [
        IconButton(onPressed: loadAnalytics, icon: const Icon(Icons.refresh)),
      ]),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(
                  mainAxisSize: MainAxisSize.min, children: [
                    Text(errorMessage!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    ElevatedButton(onPressed: loadAnalytics, child: const Text('Retry')),
                  ],
                )))
              : RefreshIndicator(
                  onRefresh: loadAnalytics,
                  child: ListView(padding: const EdgeInsets.all(16), children: [
                    const Text('Donation Summary', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 10),
                    GridView.count(
                      crossAxisCount: MediaQuery.of(context).size.width > 650 ? 3 : 2,
                      shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                      childAspectRatio: 1.8, crossAxisSpacing: 8, mainAxisSpacing: 8,
                      children: [
                        metric('Total Donations', summary['total_donations'] ?? 0, Icons.inventory_2, Colors.blue),
                        metric('Available', summary['available'] ?? 0, Icons.fastfood, Colors.green),
                        metric('Claimed', summary['claimed'] ?? 0, Icons.local_shipping, Colors.orange),
                        metric('Completed', summary['completed'] ?? 0, Icons.check_circle, Colors.teal),
                        metric('Expired', summary['expired'] ?? 0, Icons.timer_off, Colors.red),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const Text('Registered Users', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    metric('Restaurants', users['restaurants'] ?? 0, Icons.restaurant, Colors.deepOrange),
                    metric('NGOs', users['ngos'] ?? 0, Icons.volunteer_activism, Colors.teal),
                    metric('Volunteers', users['volunteers'] ?? 0, Icons.directions_walk, Colors.deepPurple),
                    const SizedBox(height: 20),
                    const Text('Monthly Donations (last 6 months)', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    if (monthly.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No monthly donation data yet.'))),
                    ...monthly.map((item) {
                      final count = int.tryParse('${item['donations']}') ?? 0;
                      final fraction = (count / maxCount).clamp(0.0, 1.0);
                      return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            Text('${item['month']}'), Text('$count donations', style: const TextStyle(fontWeight: FontWeight.bold)),
                          ]),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(value: fraction, minHeight: 10),
                        ],
                      )));
                    }),
                  ]),
                ),
    );
  }
}

// =====================================================
// PICKUP QR CODE SCANNER
// =====================================================

class PickupQrScannerScreen extends StatefulWidget {
  const PickupQrScannerScreen({super.key});

  @override
  State<PickupQrScannerScreen> createState() =>
      _PickupQrScannerScreenState();
}

class _PickupQrScannerScreenState extends State<PickupQrScannerScreen> {
  bool isProcessing = false;

  void handleQrScan(BarcodeCapture capture) {
    if (isProcessing) return;

    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.startsWith('FOODRESCUE:')) {
        isProcessing = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Pickup QR Code'),
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'Point your camera at the restaurant pickup QR code.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17),
            ),
          ),
          Expanded(
            child: MobileScanner(
              onDetect: handleQrScan,
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'The QR code will be checked by the Food Rescue server.',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}



// =====================================================
// NGO DEMAND INSIGHTS
// =====================================================

class NgoDemandInsightsScreen extends StatefulWidget {
  final String accessToken;

  const NgoDemandInsightsScreen({super.key, required this.accessToken});

  @override
  State<NgoDemandInsightsScreen> createState() =>
      _NgoDemandInsightsScreenState();
}

class _NgoDemandInsightsScreenState extends State<NgoDemandInsightsScreen> {
  final String apiUrl = 'http://127.0.0.1:8000';
  bool isLoading = true;
  String? errorMessage;
  Map<String, dynamic> insights = {};

  @override
  void initState() {
    super.initState();
    loadInsights();
  }

  Future<void> loadInsights() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final response = await http.get(
        Uri.parse('$apiUrl/ngo/demand-insights'),
        headers: {'Authorization': 'Bearer ${widget.accessToken}'},
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        setState(() {
          insights = decoded is Map<String, dynamic> ? decoded : {};
          isLoading = false;
        });
      } else {
        String message = 'Could not load demand insights (HTTP ${response.statusCode}).';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map && decoded['detail'] != null) {
            message = decoded['detail'].toString();
          }
        } catch (_) {}
        setState(() {
          errorMessage = message;
          isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        errorMessage = 'Could not connect to the server. Check that FastAPI is running.';
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final foods = insights['top_foods'] is List
        ? List<dynamic>.from(insights['top_foods'] as List)
        : <dynamic>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('NGO Demand Insights'),
        actions: [
          IconButton(
            tooltip: 'Refresh insights',
            icon: const Icon(Icons.refresh),
            onPressed: loadInsights,
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, size: 42),
                        const SizedBox(height: 12),
                        Text(errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: loadInsights,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: loadInsights,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(
                        children: [
                          Expanded(child: _insightSummary('Total claims', insights['total_claims'] ?? 0, Icons.volunteer_activism)),
                          const SizedBox(width: 10),
                          Expanded(child: _insightSummary('Completed', insights['completed_claims'] ?? 0, Icons.check_circle_outline)),
                        ],
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Most requested food',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      if (foods.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('No claim history is available yet.'),
                          ),
                        )
                      else
                        ...foods.map((item) {
                          final food = item is Map ? item : <String, dynamic>{};
                          final name = (food['food_name'] ?? 'Food').toString();
                          final claims = int.tryParse((food['claim_count'] ?? 0).toString()) ?? 0;
                          final completed = int.tryParse((food['completed_count'] ?? 0).toString()) ?? 0;
                          final inProgress = int.tryParse((food['in_progress_count'] ?? 0).toString()) ?? 0;
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(child: Text('$claims')),
                              title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text('Completed: $completed  •  In progress: $inProgress'),
                              trailing: const Icon(Icons.trending_up),
                            ),
                          );
                        }),
                      const SizedBox(height: 12),
                      Text(
                        (insights['basis'] ?? 'Based on historical donation claims.').toString(),
                        style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _insightSummary(String label, dynamic value, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Colors.green.shade700, size: 26),
            const SizedBox(height: 10),
            Text(value.toString(), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
            Text(label, style: TextStyle(color: Colors.grey.shade700)),
          ],
        ),
      ),
    );
  }
}
