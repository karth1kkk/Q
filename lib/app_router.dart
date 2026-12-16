import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/role_cache.dart';
import 'core/session.dart';
import 'core/profile.dart';
import 'features/account/personal_details_page.dart';
import 'features/auth/login_page.dart';
import 'features/auth/role_select_page.dart';
import 'features/diner/activity_page.dart';
import 'features/diner/booking_page.dart';
import 'features/diner/browse_page.dart';
import 'features/diner/diner_shell.dart';
import 'features/diner/restaurant_page.dart';
import 'features/runner/jobs_page.dart';
import 'features/runner/runner_active_job_page.dart';
import 'features/runner/runner_shell.dart';
import 'features/ops/ops_page.dart';
import 'features/shared/rating_page.dart';

final _rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouter = GoRouter(
  navigatorKey: _rootNavigatorKey,
  initialLocation: '/login',
  refreshListenable: sessionController,
  redirect: (context, state) {
    if (!sessionController.ready) {
      return null;
    }

    final session = Supabase.instance.client.auth.currentSession;
    final path = state.matchedLocation;
    final role = RoleCache.role;

    if (session == null) {
      return path == '/login' ? null : '/login';
    }

    if (role == null) {
      return path == '/role-select' ? null : '/role-select';
    }

    if (role == 'admin' && path != '/ops') {
      return '/ops';
    }
    if (role != 'admin' && ProfileCache.needsSetup && path != '/profile-setup') {
      return '/profile-setup';
    }
    if (path == '/profile-setup' && !ProfileCache.needsSetup) {
      if (role == 'admin') return '/ops';
      return role == 'runner' ? '/runner/jobs' : '/diner/browse';
    }
    if (role != 'admin' && path.startsWith('/ops')) {
      return role == 'runner' ? '/runner/jobs' : '/diner/browse';
    }
    if (role == 'diner' && path.startsWith('/runner')) {
      return '/diner/browse';
    }
    if (role == 'runner' && path.startsWith('/diner')) {
      return '/runner/jobs';
    }

    if (path == '/login' || path == '/role-select') {
      if (role == 'admin') return '/ops';
      return role == 'runner' ? '/runner/jobs' : '/diner/browse';
    }

    return null;
  },
  routes: [
    GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
    GoRoute(path: '/ops', builder: (_, _) => const OpsPage()),
    GoRoute(path: '/role-select', builder: (_, _) => const RoleSelectPage()),
    GoRoute(
      path: '/profile-setup',
      builder: (_, _) => const PersonalDetailsPage(setup: true),
    ),
    GoRoute(
      path: '/diner/profile/details',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (_, _) => const PersonalDetailsPage(),
    ),
    GoRoute(
      path: '/runner/profile/details',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (_, _) => const PersonalDetailsPage(),
    ),
    ShellRoute(
      builder: (context, state, child) => DinerShell(child: child),
      routes: [
        GoRoute(path: '/diner/browse', builder: (_, _) => const DinerBrowsePage()),
        GoRoute(path: '/diner/activity', builder: (_, _) => const DinerActivityPage()),
        GoRoute(path: '/diner/profile', builder: (_, _) => const DinerProfilePage()),
      ],
    ),
    GoRoute(
      path: '/diner/restaurant/:id',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) => RestaurantPage(
        restaurantId: state.pathParameters['id']!,
      ),
    ),
    GoRoute(
      path: '/diner/booking/:id',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) => BookingPage(
        bookingId: state.pathParameters['id']!,
      ),
    ),
    GoRoute(
      path: '/rate/:jobId',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) => RatingPage(
        jobId: state.pathParameters['jobId']!,
      ),
    ),
    ShellRoute(
      builder: (context, state, child) => RunnerShell(child: child),
      routes: [
        GoRoute(path: '/runner/jobs', builder: (_, _) => const RunnerJobsPage()),
        GoRoute(path: '/runner/profile', builder: (_, _) => const RunnerProfilePage()),
      ],
    ),
    GoRoute(
      path: '/runner/active/:jobId',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) => RunnerActiveJobPage(
        jobId: state.pathParameters['jobId']!,
      ),
    ),
  ],
);
