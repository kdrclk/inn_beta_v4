
import 'package:firebase_auth/firebase_auth.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  // Auth durumunu dinleyen stream
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  // Şu anki kullanıcı
  User? get currentUser => _auth.currentUser;

  // Giriş Yap
  Future<UserCredential?> signIn(String email, String password) async {
    try {
      return await _auth.signInWithEmailAndPassword(email: email, password: password);
    } catch (e) {
      rethrow;
    }
  }

  // Çıkış Yap
  Future<void> signOut() async {
    await _auth.signOut();
  }
}
