import 'dart:io';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path/path.dart' as path;
import 'package:crypto/crypto.dart';
import 'dart:convert';

const Color primaryBlue = Color(0xFF101C2C);
const double hourlyRate = 0.500;

const String adminEmail = 'admin@mec.edu.om';
const String adminPassword = 'Admin@123';

Database? database;

// MAIN

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  runApp(const MECSmartParkingApp());
}

class MECSmartParkingApp extends StatelessWidget {
  const MECSmartParkingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MEC Smart Parking',
      theme: ThemeData(
        primaryColor: primaryBlue,
        scaffoldBackgroundColor: const Color(0xFFF5F7FA),
        appBarTheme: const AppBarTheme(
          backgroundColor: primaryBlue,
          foregroundColor: Colors.white,
        ),
      ),
      home: const WelcomeScreen(),
    );
  }
}

// DATABASE

Future<void> createParkingSlots(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE parking_slots (
      slot TEXT PRIMARY KEY,
      isAvailable INTEGER NOT NULL,
      occupiedBy TEXT,
      checkIn TEXT
    )
  ''');
}

Future<void> createUsersTable(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE users (
      email TEXT PRIMARY KEY,
      fullName TEXT NOT NULL,
      passwordHash TEXT NOT NULL
    )
  ''');
}

Future<void> createRecordsTable(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE parking_records (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      slot TEXT,
      checkIn TEXT,
      checkOut TEXT,
      duration TEXT,
      hours INTEGER,
      fee REAL,
      studentEmail TEXT
    )
  ''');
}

Future<void> seedParkingSlots() async {
  final result = await database!.rawQuery(
    'SELECT COUNT(*) AS total FROM parking_slots',
  );

  int count = (result.first['total'] as num).toInt();

  if (count == 0) {
    Batch batch = database!.batch();

    for (int i = 1; i <= 30; i++) {
      batch.insert('parking_slots', {
        'slot': 'P$i',
        'isAvailable': i <= 20 ? 1 : 0,
        'occupiedBy': i <= 20 ? null : 'Initial Occupancy',
        'checkIn': null,
      });
    }

    await batch.commit(noResult: true);
  }
}

Future<void> openDatabaseFile() async {
  if (database != null) return;
  String databasePath = await getDatabasesPath();
  String databaseFilePath = path.join(
    databasePath,
    'mec_smart_parking.db',
  );
  database = await openDatabase(
    databaseFilePath,
    version: 3,
    onCreate: (db, version) async {
      await createRecordsTable(db);
      await createUsersTable(db);
      await createParkingSlots(db);
    },
    onUpgrade: (db, oldVersion, newVersion) async {
      if (oldVersion < 2) {
        await db.execute(
          'ALTER TABLE parking_records ADD COLUMN studentEmail TEXT',
        );
      }
      if (oldVersion < 3) {
        await createUsersTable(db);
        await createParkingSlots(db);
      }
    },
  );

  await seedParkingSlots();
}

// PASSWORD HASH

String hashPassword(String password) {
  return sha256.convert(utf8.encode(password)).toString();
}

// USER FUNCTIONS

Future<String?> registerUser(
    String fullName,
    String email,
    String password,
    ) async {
  await openDatabaseFile();

  try {
    await database!.insert('users', {
      'fullName': fullName,
      'email': email.toLowerCase().trim(),
      'passwordHash': hashPassword(password),
    });

    return null;
  } on DatabaseException catch (e) {
    if (e.isUniqueConstraintError()) {
      return 'This email is already registered';
    }

    return 'Unable to create account';
  }
}

Future<Map<String, dynamic>?> authenticateUser(
    String email,
    String password,
    ) async {
  await openDatabaseFile();

  List<Map<String, dynamic>> users = await database!.query(
    'users',
    where: 'email = ? AND passwordHash = ?',
    whereArgs: [
      email.toLowerCase().trim(),
      hashPassword(password),
    ],
  );

  if (users.isEmpty) return null;

  return users.first;
}

// PARKING SLOT FUNCTIONS

Future<List<Map<String, dynamic>>> getParkingSlots() async {
  await openDatabaseFile();

  return await database!.query(
    'parking_slots',
    orderBy: 'slot ASC',
  );
}

Future<Map<String, dynamic>?> getActiveSlot(String email) async {
  await openDatabaseFile();

  List<Map<String, dynamic>> result = await database!.query(
    'parking_slots',
    where: 'occupiedBy = ?',
    whereArgs: [email.toLowerCase().trim()],
  );

  if (result.isEmpty) return null;

  return result.first;
}

Future<bool> saveCheckIn(String slot, String email) async {
  await openDatabaseFile();

  int result = await database!.update(
    'parking_slots',
    {
      'isAvailable': 0,
      'occupiedBy': email.toLowerCase().trim(),
      'checkIn': DateTime.now().toIso8601String(),
    },
    where: 'slot = ? AND isAvailable = 1',
    whereArgs: [slot],
  );

  return result > 0;
}

Future<void> saveCheckOut(
    String slot,
    String email,
    DateTime checkIn,
    DateTime checkOut,
    int hours,
    double fee,
    ) async {
  await openDatabaseFile();

  await database!.transaction((txn) async {
    await txn.insert('parking_records', {
      'slot': slot,
      'checkIn': checkIn.toIso8601String(),
      'checkOut': checkOut.toIso8601String(),
      'duration': '$hours hour(s)',
      'hours': hours,
      'fee': fee,
      'studentEmail': email.toLowerCase().trim(),
    });

    await txn.update(
      'parking_slots',
      {
        'isAvailable': 1,
        'occupiedBy': null,
        'checkIn': null,
      },
      where: 'slot = ? AND occupiedBy = ?',
      whereArgs: [slot, email.toLowerCase().trim()],
    );
  });
}

// RECORD FUNCTIONS

Future<void> addRecord(Map<String, dynamic> record) async {
  await openDatabaseFile();

  await database!.insert(
    'parking_records',
    record,
  );
}

Future<List<Map<String, dynamic>>> getRecords() async {
  await openDatabaseFile();

  return await database!.query(
    'parking_records',
    orderBy: 'id DESC',
  );
}

Future<void> deleteOneRecord(int id) async {
  await openDatabaseFile();

  await database!.delete(
    'parking_records',
    where: 'id = ?',
    whereArgs: [id],
  );
}

Future<void> deleteAllRecords() async {
  await openDatabaseFile();

  await database!.delete('parking_records');
}

// HELPERS

String formatDateTime(String? value) {
  if (value == null || value.isEmpty) return 'Not available';

  DateTime? date = DateTime.tryParse(value);

  if (date == null) return value;

  DateTime local = date.toLocal();

  String hour = local.hour > 12
      ? '${local.hour - 12}'
      : local.hour == 0
      ? '12'
      : '${local.hour}';

  String minute = local.minute.toString().padLeft(2, '0');

  String period = local.hour >= 12 ? 'PM' : 'AM';

  return '$hour:$minute $period';
}

int calculateHours(DateTime start, DateTime end) {
  int minutes = end.difference(start).inMinutes;

  if (minutes <= 0) return 1;

  return (minutes / 60).ceil();
}

double calculateFee(int hours) {
  return hours * hourlyRate;
}

bool isValidEmail(String email) {
  return RegExp(
    r'^[\w.+-]+@[\w-]+\.[\w.-]+$',
  ).hasMatch(email);
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

// WELCOME SCREEN

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'images/images1.jpg',
            fit: BoxFit.cover,
          ),
          Container(
            color: Colors.white.withOpacity(0.50),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(25),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.local_parking,
                    size: 85,
                    color: primaryBlue,
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'MEC SMART PARKING',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: primaryBlue,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Find your parking space easily',
                    style: TextStyle(
                      fontSize: 16,
                      color: primaryBlue,
                    ),
                  ),
                  const SizedBox(height: 40),
                  SizedBox(
                    width: 250,
                    height: 55,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryBlue,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const LoginScreen(),
                          ),
                        );
                      },
                      child: const Text(
                        'Login',
                        style: TextStyle(fontSize: 18),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// LOGIN SCREEN

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  bool isLoading = false;

  Future<void> login(bool isAdmin) async {
    String email = emailController.text.trim();
    String password = passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      showMessage(context, 'Please enter your email and password');
      return;
    }

    if (!isValidEmail(email)) {
      showMessage(context, 'Please enter a valid email address');
      return;
    }

    if (isAdmin) {
      if (email.toLowerCase() != adminEmail ||
          password != adminPassword) {
        showMessage(context, 'Incorrect admin email or password');
        return;
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => const AdminDashboardScreen(),
        ),
      );

      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      Map<String, dynamic>? user = await authenticateUser(
        email,
        password,
      );

      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      if (user == null) {
        showMessage(
          context,
          'Account not found or password is incorrect',
        );
        return;
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => StudentHomeScreen(
            studentEmail: user['email'],
            studentName: user['fullName'],
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      showMessage(context, 'Login error: $e');
    }
  }

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Login'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(25),
        child: Column(
          children: [
            const SizedBox(height: 35),
            const Icon(
              Icons.local_parking,
              size: 75,
              color: primaryBlue,
            ),
            const SizedBox(height: 20),
            const Text(
              'Welcome to MEC Smart Parking',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 35),
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.email),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Password',
                prefixIcon: Icon(Icons.lock),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 30),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryBlue,
                  foregroundColor: Colors.white,
                ),
                onPressed: isLoading ? null : () => login(false),
                child: isLoading
                    ? const CircularProgressIndicator(
                  color: Colors.white,
                )
                    : const Text('Student Login'),
              ),
            ),
            const SizedBox(height: 15),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: primaryBlue,
                ),
                onPressed: () => login(true),
                child: const Text('Admin Login'),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text("Don't have an account? "),
                TextButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const RegisterScreen(),
                      ),
                    );
                  },
                  child: const Text('Register'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// REGISTER SCREEN

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final nameController = TextEditingController();
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  final confirmPasswordController = TextEditingController();

  bool hidePassword = true;
  bool hideConfirmPassword = true;
  bool isLoading = false;

  Future<void> register() async {
    String name = nameController.text.trim();
    String email = emailController.text.trim();
    String password = passwordController.text;
    String confirmPassword = confirmPasswordController.text;

    if (name.isEmpty ||
        email.isEmpty ||
        password.isEmpty ||
        confirmPassword.isEmpty) {
      showMessage(context, 'Please fill in all fields');
      return;
    }

    if (name.length < 2) {
      showMessage(context, 'Please enter your full name');
      return;
    }

    if (!isValidEmail(email)) {
      showMessage(context, 'Please enter a valid email address');
      return;
    }

    if (password.length < 8 ||
        !RegExp(r'[A-Z]').hasMatch(password) ||
        !RegExp(r'[a-z]').hasMatch(password) ||
        !RegExp(r'[0-9]').hasMatch(password)) {
      showMessage(
        context,
        'Password needs 8 characters, uppercase, lowercase and a number',
      );
      return;
    }

    if (password != confirmPassword) {
      showMessage(context, 'Passwords do not match');
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      String? error = await registerUser(name, email, password);

      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      if (error != null) {
        showMessage(context, error);
        return;
      }

      showMessage(context, 'Account created successfully');

      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      showMessage(context, 'Registration error: $e');
    }
  }

  @override
  void dispose() {
    nameController.dispose();
    emailController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Register'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(25),
        child: Column(
          children: [
            const SizedBox(height: 20),
            const Icon(
              Icons.person_add_alt_1,
              size: 70,
              color: primaryBlue,
            ),
            const SizedBox(height: 15),
            const Text(
              'Create Student Account',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: primaryBlue,
              ),
            ),
            const SizedBox(height: 30),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Full Name',
                prefixIcon: Icon(Icons.person),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.email),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: passwordController,
              obscureText: hidePassword,
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock),
                suffixIcon: IconButton(
                  icon: Icon(
                    hidePassword ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () {
                    setState(() {
                      hidePassword = !hidePassword;
                    });
                  },
                ),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: confirmPasswordController,
              obscureText: hideConfirmPassword,
              decoration: InputDecoration(
                labelText: 'Confirm Password',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  icon: Icon(
                    hideConfirmPassword
                        ? Icons.visibility
                        : Icons.visibility_off,
                  ),
                  onPressed: () {
                    setState(() {
                      hideConfirmPassword = !hideConfirmPassword;
                    });
                  },
                ),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Password must contain at least 8 characters, '
                    'one uppercase letter, one lowercase letter and one number.',
                style: TextStyle(
                  color: Colors.grey,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(height: 25),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryBlue,
                  foregroundColor: Colors.white,
                ),
                onPressed: isLoading ? null : register,
                child: isLoading
                    ? const CircularProgressIndicator(
                  color: Colors.white,
                )
                    : const Text('Create Account'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// STUDENT DASHBOARD

class StudentHomeScreen extends StatefulWidget {
  final String studentEmail;
  final String studentName;

  const StudentHomeScreen({
    super.key,
    required this.studentEmail,
    required this.studentName,
  });

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  List<bool> parkingSlots = List.generate(30, (index) => index < 20);

  int? selectedSlot;
  int? activeSlot;
  DateTime? checkInTime;

  bool loading = true;

  @override
  void initState() {
    super.initState();
    loadParkingData();
  }

  Future<void> loadParkingData() async {
    try {
      List<Map<String, dynamic>> slots = await getParkingSlots();
      Map<String, dynamic>? active = await getActiveSlot(
        widget.studentEmail,
      );

      if (!mounted) return;

      setState(() {
        parkingSlots = slots.map((slot) {
          return (slot['isAvailable'] as int) == 1;
        }).toList();

        if (active != null) {
          activeSlot = int.parse(
            active['slot'].toString().replaceAll('P', ''),
          ) - 1;

          if (active['checkIn'] != null) {
            checkInTime = DateTime.parse(
              active['checkIn'],
            ).toLocal();
          }
        } else {
          activeSlot = null;
          checkInTime = null;
        }

        loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        loading = false;
      });

      showMessage(context, 'Unable to load parking data: $e');
    }
  }

  void selectSlot(int index) {
    if (!parkingSlots[index]) {
      showMessage(context, 'This parking slot is occupied');
    } else if (activeSlot != null) {
      showMessage(context, 'Please check out first');
    } else {
      setState(() {
        selectedSlot = index;
      });
    }
  }

  Future<void> checkIn() async {
    if (selectedSlot == null) {
      showMessage(context, 'Please select a parking slot');
      return;
    }

    if (activeSlot != null) {
      showMessage(context, 'You already have an active parking session');
      return;
    }

    String slot = 'P${selectedSlot! + 1}';

    try {
      bool success = await saveCheckIn(
        slot,
        widget.studentEmail,
      );

      if (!mounted) return;

      if (!success) {
        showMessage(context, 'This parking slot is no longer available');
        await loadParkingData();
        return;
      }

      setState(() {
        activeSlot = selectedSlot;
        checkInTime = DateTime.now();
        parkingSlots[selectedSlot!] = false;
        selectedSlot = null;
      });

      showMessage(context, 'Successfully checked in to $slot');
    } catch (e) {
      if (!mounted) return;
      showMessage(context, 'Check-in error: $e');
    }
  }

  void calculateParkingFee() {
    if (activeSlot == null || checkInTime == null) {
      showMessage(context, 'You are not checked in');
      return;
    }

    int hours = calculateHours(
      checkInTime!,
      DateTime.now(),
    );

    double fee = calculateFee(hours);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Parking Fee'),
        content: Text(
          'Parking Slot: P${activeSlot! + 1}\n'
              'Duration: $hours hour(s)\n'
              'Hourly Rate: 0.500 OMR\n'
              'Total Fee: ${fee.toStringAsFixed(3)} OMR',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> checkOut() async {
    if (activeSlot == null || checkInTime == null) {
      showMessage(context, 'Please check in first');
      return;
    }

    DateTime now = DateTime.now();

    int hours = calculateHours(
      checkInTime!,
      now,
    );

    double fee = calculateFee(hours);

    String slot = 'P${activeSlot! + 1}';

    try {
      await saveCheckOut(
        slot,
        widget.studentEmail,
        checkInTime!,
        now,
        hours,
        fee,
      );

      if (!mounted) return;

      setState(() {
        parkingSlots[activeSlot!] = true;
        activeSlot = null;
        checkInTime = null;
      });

      showMessage(
        context,
        'Check-out successful. Fee: ${fee.toStringAsFixed(3)} OMR',
      );
    } catch (e) {
      if (!mounted) return;
      showMessage(context, 'Error saving transaction: $e');
    }
  }

  void openRecords() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => MyParkingRecordsScreen(
          studentEmail: widget.studentEmail,
        ),
      ),
    );
  }

  void logout() {
    if (activeSlot != null) {
      showMessage(context, 'Please check out before logout');
    } else {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (context) => const WelcomeScreen(),
        ),
            (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    int availableCount = parkingSlots.where((slot) => slot).length;
    int occupiedCount = 30 - availableCount;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Student Dashboard'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: loadParkingData,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: logout,
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Welcome, ${widget.studentName}',
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.bold,
                color: primaryBlue,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              widget.studentEmail,
              style: const TextStyle(
                color: Colors.grey,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  child: countCard(
                    'Available',
                    availableCount,
                    Colors.green,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: countCard(
                    'Occupied',
                    occupiedCount,
                    Colors.red,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Text(
              'Select Your Parking Slot',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: List.generate(parkingSlots.length, (index) {
                return GestureDetector(
                  onTap: () => selectSlot(index),
                  child: Container(
                    width: 75,
                    height: 65,
                    decoration: BoxDecoration(
                      color: !parkingSlots[index]
                          ? Colors.red
                          : selectedSlot == index
                          ? Colors.blue
                          : Colors.green,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'P${index + 1}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 20),
            if (activeSlot != null)
              Text(
                'Current Slot: P${activeSlot! + 1}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 45,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryBlue,
                  foregroundColor: Colors.white,
                ),
                onPressed: checkIn,
                child: const Text('Check-in'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 45,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange,
                  foregroundColor: Colors.white,
                ),
                onPressed: calculateParkingFee,
                child: const Text('Calculate Parking Fee'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 45,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                ),
                onPressed: checkOut,
                child: const Text('Check-out'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 45,
              child: OutlinedButton(
                onPressed: openRecords,
                child: const Text('My Parking Records'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget countCard(String title, int count, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          children: [
            Text(
              '$count',
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            Text(title),
          ],
        ),
      ),
    );
  }
}

// MY PARKING RECORDS

class MyParkingRecordsScreen extends StatefulWidget {
  final String studentEmail;

  const MyParkingRecordsScreen({
    super.key,
    required this.studentEmail,
  });

  @override
  State<MyParkingRecordsScreen> createState() =>
      _MyParkingRecordsScreenState();
}

class _MyParkingRecordsScreenState
    extends State<MyParkingRecordsScreen> {
  List<Map<String, dynamic>> records = [];
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    loadRecords();
  }

  Future<void> loadRecords() async {
    try {
      List<Map<String, dynamic>> data = await getRecords();

      List<Map<String, dynamic>> myRecords = data.where((record) {
        return record['studentEmail'] == widget.studentEmail;
      }).toList();

      if (!mounted) return;

      setState(() {
        records = myRecords;
        loading = false;
        error = '';
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        loading = false;
        error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Parking Records'),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error.isNotEmpty
          ? Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.error_outline,
                color: Colors.red,
                size: 45,
              ),
              const SizedBox(height: 12),
              const Text('Unable to load parking records'),
              const SizedBox(height: 8),
              Text(error),
              const SizedBox(height: 15),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    loading = true;
                  });
                  loadRecords();
                },
                child: const Text('Try Again'),
              ),
            ],
          ),
        ),
      )
          : records.isEmpty
          ? const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.history,
              size: 65,
              color: Colors.grey,
            ),
            SizedBox(height: 15),
            Text(
              'No parking records found',
              style: TextStyle(fontSize: 17),
            ),
          ],
        ),
      )
          : RefreshIndicator(
        onRefresh: loadRecords,
        child: ListView.builder(
          padding: const EdgeInsets.all(15),
          itemCount: records.length,
          itemBuilder: (context, index) {
            Map<String, dynamic> record = records[index];

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Parking Slot: ${record['slot']}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: primaryBlue,
                      ),
                    ),
                    const Divider(),
                    Text(
                      'Student Email: ${record['studentEmail'] ?? 'Not available'}',
                    ),
                    Text(
                      'Check-in: ${formatDateTime(record['checkIn']?.toString())}',
                    ),
                    Text(
                      'Check-out: ${formatDateTime(record['checkOut']?.toString())}',
                    ),
                    Text('Duration: ${record['duration']}'),
                    const SizedBox(height: 8),
                    Text(
                      'Total Fee: ${((record['fee'] ?? 0) as num).toStringAsFixed(3)} OMR',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.green,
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

// ADMIN DASHBOARD

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() =>
      _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  List<Map<String, dynamic>> slots = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    loadSlots();
  }

  Future<void> loadSlots() async {
    try {
      List<Map<String, dynamic>> data = await getParkingSlots();

      if (!mounted) return;

      setState(() {
        slots = data;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        loading = false;
      });

      showMessage(context, 'Unable to load parking slots: $e');
    }
  }

  void logout() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (context) => const WelcomeScreen(),
      ),
          (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    int available = slots.where((slot) {
      return slot['isAvailable'] == 1;
    }).length;

    int occupied = slots.length - available;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Dashboard'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: loadSlots,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: logout,
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Parking Management',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: primaryBlue,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: adminCountCard(
                    'Available',
                    '$available',
                    Colors.green,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: adminCountCard(
                    'Occupied',
                    '$occupied',
                    Colors.red,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Text(
              'Parking Slots',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: GridView.builder(
                itemCount: slots.length,
                gridDelegate:
                const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 1.3,
                ),
                itemBuilder: (context, index) {
                  bool isAvailable =
                      slots[index]['isAvailable'] == 1;

                  return Container(
                    decoration: BoxDecoration(
                      color: isAvailable ? Colors.green : Colors.red,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      slots[index]['slot'],
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  );
                },
              ),
            ),
            SizedBox(
              width: double.infinity,
              height: 45,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) =>
                      const ManageParkingRecordsScreen(),
                    ),
                  );
                },
                child: const Text('Manage Parking Records'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 45,
              child: OutlinedButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const AdminAccountScreen(),
                    ),
                  );
                },
                child: const Text('Admin Account'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget adminCountCard(String title, String count, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          children: [
            Text(
              count,
              style: TextStyle(
                fontSize: 25,
                color: color,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(title),
          ],
        ),
      ),
    );
  }
}

// MANAGE PARKING RECORDS

class ManageParkingRecordsScreen extends StatefulWidget {
  const ManageParkingRecordsScreen({super.key});

  @override
  State<ManageParkingRecordsScreen> createState() =>
      _ManageParkingRecordsScreenState();
}

class _ManageParkingRecordsScreenState
    extends State<ManageParkingRecordsScreen> {
  List<Map<String, dynamic>> records = [];
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    loadRecords();
  }

  Future<void> loadRecords() async {
    try {
      List<Map<String, dynamic>> data = await getRecords();

      if (!mounted) return;

      setState(() {
        records = data;
        loading = false;
        error = '';
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        loading = false;
        error = e.toString();
      });
    }
  }

  Future<void> deleteRecord(int id) async {
    try {
      await deleteOneRecord(id);
      await loadRecords();

      if (!mounted) return;

      showMessage(context, 'Record deleted successfully');
    } catch (e) {
      if (!mounted) return;

      showMessage(context, 'Error: $e');
    }
  }

  Future<void> resetRecords() async {
    bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset All Records'),
        content: const Text(
          'Are you sure you want to delete all parking records?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete All'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await deleteAllRecords();
        await loadRecords();

        if (!mounted) return;

        showMessage(context, 'All records deleted');
      } catch (e) {
        if (!mounted) return;

        showMessage(context, 'Error: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Parking Records'),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error.isNotEmpty
          ? Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(error),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  loading = true;
                });
                loadRecords();
              },
              child: const Text('Try Again'),
            ),
          ],
        ),
      )
          : records.isEmpty
          ? const Center(
        child: Text('No parking records available'),
      )
          : ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: records.length,
        itemBuilder: (context, index) {
          Map<String, dynamic> record = records[index];

          return Card(
            child: ListTile(
              title: Text(
                'Slot: ${record['slot']}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Text(
                'Student Email: ${record['studentEmail'] ?? 'Not available'}\n'
                    'Check-in: ${formatDateTime(record['checkIn']?.toString())}\n'
                    'Check-out: ${formatDateTime(record['checkOut']?.toString())}\n'
                    'Duration: ${record['duration']}\n'
                    'Fee: ${((record['fee'] ?? 0) as num).toStringAsFixed(3)} OMR',
              ),
              isThreeLine: true,
              trailing: IconButton(
                icon: const Icon(
                  Icons.delete,
                  color: Colors.red,
                ),
                onPressed: () {
                  deleteRecord(record['id'] as int);
                },
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              height: 45,
              child: ElevatedButton(
                onPressed: resetRecords,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Reset All Records'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 45,
              child: OutlinedButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ParkingReportScreen(),
                    ),
                  );
                },
                child: const Text('Report View'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// PARKING REPORT

class ParkingReportScreen extends StatefulWidget {
  const ParkingReportScreen({super.key});

  @override
  State<ParkingReportScreen> createState() => _ParkingReportScreenState();
}

class _ParkingReportScreenState extends State<ParkingReportScreen> {
  List<Map<String, dynamic>> records = [];
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    loadReport();
  }

  Future<void> loadReport() async {
    try {
      List<Map<String, dynamic>> data = await getRecords();

      if (!mounted) return;

      setState(() {
        records = data;
        loading = false;
        error = '';
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        loading = false;
        error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    int totalHours = 0;
    double totalFees = 0;

    for (var record in records) {
      totalHours += ((record['hours'] ?? 0) as num).toInt();
      totalFees += ((record['fee'] ?? 0) as num).toDouble();
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Parking Report'),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error.isNotEmpty
          ? Center(child: Text(error))
          : Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            reportCard(
              'Total Parking Records',
              '${records.length}',
              Icons.receipt_long,
            ),
            reportCard(
              'Total Parking Hours',
              '$totalHours hours',
              Icons.access_time,
            ),
            reportCard(
              'Total Parking Fees',
              '${totalFees.toStringAsFixed(3)} OMR',
              Icons.payments,
            ),
            reportCard(
              'Hourly Rate',
              '0.500 OMR',
              Icons.local_parking,
            ),
          ],
        ),
      ),
    );
  }

  Widget reportCard(String title, String value, IconData icon) {
    return Card(
      margin: const EdgeInsets.only(bottom: 15),
      child: ListTile(
        leading: Icon(
          icon,
          color: primaryBlue,
          size: 30,
        ),
        title: Text(title),
        subtitle: Text(
          value,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: primaryBlue,
          ),
        ),
      ),
    );
  }
}

// ADMIN ACCOUNT

class AdminAccountScreen extends StatelessWidget {
  const AdminAccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Account'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const CircleAvatar(
              radius: 45,
              backgroundColor: primaryBlue,
              child: Icon(
                Icons.person,
                color: Colors.white,
                size: 50,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'System Administrator',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            const Text(adminEmail),
            const Spacer(),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  Navigator.pushAndRemoveUntil(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const WelcomeScreen(),
                    ),
                        (route) => false,
                  );
                },
                child: const Text('Logout'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
////

