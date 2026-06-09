import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/auth_provider.dart';
import 'pages/login_page.dart';
import 'pages/register_page.dart';
import 'pages/forgot_password_page.dart';
import 'pages/main_screen.dart';
import 'pages/home_page.dart';
import 'pages/permission_page.dart';
import 'pages/request_assistance_page.dart';
import 'pages/searching_workshop_page.dart';
import 'pages/quotes_page.dart';
import 'pages/tracking_page.dart';
import 'pages/checkout_page.dart';
import 'pages/rating_page.dart';
import 'pages/mechanic_main_screen.dart';
import 'pages/mechanic_home_page.dart';
import 'pages/mechanic_job_details_page.dart';
import 'pages/workshop_order_details_page.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'theme.dart';
import 'package:workmanager/workmanager.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'services/offline_db_service.dart';
import 'package:dio/dio.dart';
import 'dart:convert';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      final offlineDb = OfflineDbService();
      final actions = await offlineDb.getPendingActions();
      if (actions.isEmpty) return Future.value(true);
      
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
      ));
      
      for (var action in actions) {
        try {
          String url = action['url'];
          String method = action['method'];
          dynamic body;
          if (action['body'] != null && action['body'].isNotEmpty) {
             body = jsonDecode(action['body']);
          }
          Map<String, dynamic> headers = {};
          if (action['headers'] != null && action['headers'].isNotEmpty) {
             headers = jsonDecode(action['headers']);
          }
          
          final options = Options(method: method, headers: headers);
          final res = await dio.request(url, data: body, options: options);
          if (res.statusCode != null && res.statusCode! >= 200 && res.statusCode! < 300) {
            await offlineDb.markAsCompleted(action['uuid_offline']);
          } else {
            await offlineDb.markAsError(action['uuid_offline']);
          }
        } catch (e) {
           if (e is DioException && e.response != null && e.response!.statusCode! >= 400 && e.response!.statusCode! < 500) {
             await offlineDb.markAsError(action['uuid_offline']);
           }
        }
      }
    } catch (e) {
      return Future.value(false);
    }
    return Future.value(true);
  });
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  print("Manejando mensaje en segundo plano: ${message.messageId}");
}

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin = FlutterLocalNotificationsPlugin();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  
  // Solicitar permisos de notificación explícitos (Requerido en Android 13+)
  FirebaseMessaging messaging = FirebaseMessaging.instance;
  await messaging.requestPermission(
    alert: true,
    announcement: false,
    badge: true,
    carPlay: false,
    criticalAlert: false,
    provisional: false,
    sound: true,
  );

  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  Workmanager().initialize(
    callbackDispatcher,
    isInDebugMode: false,
  );

  // Inicializar Notificaciones Locales
  const AndroidInitializationSettings initializationSettingsAndroid = AndroidInitializationSettings('@mipmap/launcher_icon');
  const InitializationSettings initializationSettings = InitializationSettings(android: initializationSettingsAndroid);
  await flutterLocalNotificationsPlugin.initialize(settings: initializationSettings);





  FirebaseMessaging.onMessage.listen((RemoteMessage message) {
    if (message.notification != null) {
      // Mostrar notificación tipo banner (Sistema)
      flutterLocalNotificationsPlugin.show(
        id: message.notification.hashCode,
        title: message.notification!.title,
        body: message.notification!.body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'asistcar_channel', 
            'AsistCar Notifications',
            channelDescription: 'Notificaciones importantes de AsistCar',
            importance: Importance.max,
            priority: Priority.high,
            showWhen: true,
            icon: '@mipmap/launcher_icon',
          ),
        ),
      );
    }

  });
  
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
      ],
      child: MaterialApp(
        title: 'AsistCar',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        navigatorKey: navigatorKey,
        builder: (context, child) {
          return Stack(
            children: [
              ?child,
              Positioned(
                top: 50,
                left: 0,
                right: 0,
                child: StreamBuilder<List<ConnectivityResult>>(
                  stream: Connectivity().onConnectivityChanged,
                  builder: (context, snapshot) {
                    final results = snapshot.data ?? [];
                    if (results.contains(ConnectivityResult.none)) {
                      return Material(
                        color: Colors.transparent,
                        child: Container(
                          color: Colors.redAccent,
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                          child: const Text(
                            'Modo Offline. Cambios pendientes.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ),
                      );
                    } else if (snapshot.hasData && !results.contains(ConnectivityResult.none)) {
                       Workmanager().registerOneOffTask(
                         "sync-offline-task",
                         "syncOfflineData",
                         constraints: Constraints(networkType: NetworkType.connected),
                       );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ],
          );
        },
        initialRoute: '/',
        routes: {
          '/': (context) => const LoginPage(),
          '/register': (context) => const RegisterPage(),
          '/forgot_password': (context) => const ForgotPasswordPage(),
          '/main': (context) => const MainScreen(),
          '/home': (context) => const HomePage(),
          '/permissions': (context) => const PermissionPage(),
          '/request': (context) => const RequestAssistancePage(),
          '/searching': (context) => const SearchingWorkshopPage(),
          '/quotes': (context) => const QuotesPage(),
          '/tracking': (context) => const TrackingPage(),
          '/checkout': (context) => const CheckoutPage(),
          '/rating': (context) => const RatingPage(),
          '/mechanic_home': (context) {
            final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
            final idTecnico = args?['id_tecnico'] ?? 1;
            return MechanicHomePage(idTecnico: idTecnico);
          },
          '/mechanic_main': (context) => const MechanicMainScreen(),
          '/mechanic_job_details': (context) => const MechanicJobDetailsPage(),
          '/workshop_order': (context) => const WorkshopOrderDetailsPage(),
        },
      ),
    );
  }
}
