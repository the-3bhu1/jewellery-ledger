import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/company_code_screen.dart';
import '../auth/login_screen.dart';
import 'audit.dart';

/// A client (company) using the app. Every client has its own Firebase project; its
/// connection details are listed under `clients/{CODE}` in the platform project.
class ClientInfo {
  final String code;
  final String name;
  final String? logoUrl;
  final FirebaseOptions options;

  const ClientInfo({required this.code, required this.name, this.logoUrl, required this.options});

  factory ClientInfo.fromMap(String code, Map<String, dynamic> data) => ClientInfo(
        code: code,
        name: data['name'] as String? ?? code,
        logoUrl: data['logoUrl'] as String?,
        options: FirebaseOptions(
          apiKey: data['apiKey'] as String,
          appId: data['appId'] as String,
          messagingSenderId: data['messagingSenderId'] as String,
          projectId: data['projectId'] as String,
          storageBucket: data['storageBucket'] as String?,
        ),
      );

  Map<String, dynamic> toMap() => {
        'code': code,
        'name': name,
        'logoUrl': logoUrl,
        'apiKey': options.apiKey,
        'appId': options.appId,
        'messagingSenderId': options.messagingSenderId,
        'projectId': options.projectId,
        'storageBucket': options.storageBucket,
      };
}

/// A person who can use a client's data, stored at `users/{uid}` in the client project.
class AppUser {
  final String uid;
  final String name;
  final String login; // Username, or email for people who sign in with one
  final String role; // 'admin' or 'staff'
  final bool active;

  const AppUser({required this.uid, required this.name, required this.login, required this.role, required this.active});

  factory AppUser.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? {};
    return AppUser(
      uid: doc.id,
      name: data['name'] as String? ?? '',
      login: data['username'] as String? ?? data['email'] as String? ?? '',
      role: data['role'] as String? ?? 'staff',
      active: data['active'] == true,
    );
  }

  bool get isAdmin => role == 'admin';
}

/// Thrown when the login is valid but the person has no (active) access to this company.
class AccessDeniedException implements Exception {
  final String message;
  const AccessDeniedException(this.message);
  @override
  String toString() => message;
}

/// Connects the app to the selected client's Firebase project and tracks the signed-in user.
class TenantService extends GetxService {
  static const _clientKey = 'selectedClient';

  ClientInfo? _client;
  FirebaseApp? _app;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSubscription;

  final Rxn<AppUser> currentUser = Rxn<AppUser>();

  /// Logo uploaded by the company's admin (null = use the default logo).
  final Rxn<Uint8List> logo = Rxn<Uint8List>();

  bool get hasClient => _client != null;
  ClientInfo get client => _client!;
  FirebaseFirestore get firestore => FirebaseFirestore.instanceFor(app: _app!);
  FirebaseAuth get auth => FirebaseAuth.instanceFor(app: _app!);
  bool get isAdmin => currentUser.value?.isAdmin ?? false;

  /// The platform project (the default Firebase app) holds the directory of clients.
  FirebaseFirestore get _platform => FirebaseFirestore.instance;

  static String normalizeCode(String code) => code.trim().toUpperCase();

  /// Looks up a company code in the platform directory. Returns null if it doesn't exist.
  Future<ClientInfo?> lookupClient(String code) async {
    final normalized = normalizeCode(code);
    if (normalized.isEmpty) return null;
    final doc = await _platform.collection('clients').doc(normalized).get();
    if (!doc.exists) return null;
    return ClientInfo.fromMap(normalized, doc.data()!);
  }

  /// Remembers [client] on this phone and connects to its Firebase project.
  Future<void> selectClient(ClientInfo client) async {
    await _connect(client);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_clientKey, jsonEncode(client.toMap()));
  }

  /// Reconnects to the company chosen earlier on this phone (works offline).
  /// Returns false if no company has been chosen yet.
  Future<bool> restoreClient() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_clientKey);
    if (saved == null) return false;
    final data = jsonDecode(saved) as Map<String, dynamic>;
    await _connect(ClientInfo.fromMap(data['code'] as String, data));
    unawaited(_refreshClient());
    return true;
  }

  /// Picks up a changed name or logo from the directory; takes full effect on next launch.
  Future<void> _refreshClient() async {
    try {
      final latest = await lookupClient(client.code);
      if (latest == null) return;
      _client = ClientInfo(code: latest.code, name: latest.name, logoUrl: latest.logoUrl, options: client.options);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_clientKey, jsonEncode(latest.toMap()));
    } catch (_) {
      // Offline or directory unreachable: keep using the saved details.
    }
  }

  Future<void> _connect(ClientInfo client) async {
    final appName = 'client_${client.code}';
    _client = client;
    _app = Firebase.apps.where((app) => app.name == appName).firstOrNull ??
        await Firebase.initializeApp(name: appName, options: client.options);
    await _loadLogo();
  }

  // The logo is kept in the company's own database (`settings/branding`, readable before
  // login) and cached on the phone so it shows instantly, even offline.
  String get _logoKey => 'logo_${client.code}';
  DocumentReference<Map<String, dynamic>> get _brandingDoc => firestore.collection('settings').doc('branding');

  Future<void> _loadLogo() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(_logoKey);
    logo.value = cached == null ? null : base64Decode(cached);
    unawaited(refreshLogo());
  }

  Future<void> refreshLogo() async {
    try {
      final data = (await _brandingDoc.get()).data()?['logo'];
      final bytes = data is Blob ? data.bytes : null;
      logo.value = bytes;
      final prefs = await SharedPreferences.getInstance();
      if (bytes == null) {
        await prefs.remove(_logoKey);
      } else {
        await prefs.setString(_logoKey, base64Encode(bytes));
      }
    } catch (_) {
      // Offline: keep the cached logo.
    }
  }

  /// Saves (or with null, removes) the company logo for everyone (admin only).
  Future<void> setLogo(Uint8List? bytes) async {
    await _brandingDoc.set({'logo': bytes == null ? null : Blob(bytes), 'updatedAt': Timestamp.now()});
    await refreshLogo();
  }

  /// Usernames are stored as Firebase Auth emails of the form `<username>@<code>.users.app`.
  String emailForLogin(String login) {
    final trimmed = login.trim().toLowerCase();
    return trimmed.contains('@') ? trimmed : '$trimmed@${client.code.toLowerCase()}.users.app';
  }

  static bool isRealEmail(String login) => login.contains('@');

  /// How long sign-in waits on the network before giving up, instead of spinning forever on a
  /// connection that lets requests start but never answers (seen on Jio Fiber).
  static const serverTimeout = Duration(seconds: 15);

  /// Throws [TimeoutException] or a [FirebaseException] with code 'unavailable' when the
  /// server can't be reached.
  Future<void> signIn(String login, String password) async {
    await auth.signInWithEmailAndPassword(email: emailForLogin(login), password: password).timeout(serverTimeout);
    if (!await loadCurrentUser()) {
      await auth.signOut();
      throw const AccessDeniedException("This account doesn't have access to this company. Ask your admin.");
    }
  }

  /// Loads the signed-in user's profile. Returns false if they are not (or no longer) allowed in.
  Future<bool> loadCurrentUser() async {
    final user = auth.currentUser;
    if (user == null) return false;
    final ref = firestore.collection('users').doc(user.uid);
    DocumentSnapshot<Map<String, dynamic>> doc;
    try {
      doc = await ref.get().timeout(serverTimeout);
    } on TimeoutException {
      // The profile saved on this phone is enough to open the app with its saved data; the
      // watch below signs them out if access was removed meanwhile. Throws if none is saved.
      doc = await ref.get(const GetOptions(source: Source.cache));
    }
    if (!doc.exists) return false;
    final appUser = AppUser.fromDoc(doc);
    if (!appUser.active) return false;
    currentUser.value = appUser;
    _watchCurrentUser(user.uid);
    return true;
  }

  /// Signs the user out as soon as an admin deactivates them, and keeps their role up to date.
  void _watchCurrentUser(String uid) {
    _userSubscription?.cancel();
    _userSubscription = firestore.collection('users').doc(uid).snapshots().listen((doc) {
      final appUser = doc.exists ? AppUser.fromDoc(doc) : null;
      if (appUser == null || !appUser.active) {
        signOut(message: 'Your access has been removed. Contact your admin.');
      } else {
        currentUser.value = appUser;
      }
    }, onError: (_) {});
  }

  Future<void> signOut({String? message}) async {
    await _userSubscription?.cancel();
    _userSubscription = null;
    currentUser.value = null;
    await auth.signOut();
    Get.offAll(() => LoginScreen(message: message));
  }

  /// Forgets the company on this phone so another company code can be entered.
  Future<void> switchCompany() async {
    await _userSubscription?.cancel();
    _userSubscription = null;
    currentUser.value = null;
    if (_app != null) await auth.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_clientKey);
    _client = null;
    _app = null;
    logo.value = null;
    Get.offAll(() => const CompanyCodeScreen());
  }

  /// Creates a login for a new staff member (admin only).
  ///
  /// Uses a temporary second Firebase app, because creating an account signs into it,
  /// and that must not sign the admin out of their own session.
  Future<void> createUser({
    required String name,
    required String login,
    required String password,
    required String role,
  }) async {
    final email = emailForLogin(login);
    final temporaryApp = await Firebase.initializeApp(
      name: 'create_user_${DateTime.now().millisecondsSinceEpoch}',
      options: client.options,
    );
    try {
      final temporaryAuth = FirebaseAuth.instanceFor(app: temporaryApp);
      final credential = await temporaryAuth.createUserWithEmailAndPassword(email: email, password: password);
      final uid = credential.user!.uid;
      final batch = firestore.batch()
        ..set(firestore.collection('users').doc(uid), {
          'name': name.trim(),
          if (!isRealEmail(login)) 'username': login.trim().toLowerCase(),
          'email': email,
          'role': role,
          'active': true,
          'createdAt': Timestamp.now(),
        });
      Audit.log(batch, 'user.add', {'userId': uid, 'userName': name.trim(), 'after': {'role': role}});
      await batch.commit();
      await temporaryAuth.signOut();
    } finally {
      await temporaryApp.delete();
    }
  }

  Future<void> changePassword(String currentPassword, String newPassword) async {
    final user = auth.currentUser!;
    await user.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: user.email!, password: currentPassword),
    );
    await user.updatePassword(newPassword);
  }
}
