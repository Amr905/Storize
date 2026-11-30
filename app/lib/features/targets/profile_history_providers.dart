import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_domain/storize_domain.dart';

/// The saved profile versions of one target, newest first, live (FR-84).
/// Empty when profile history is not wired.
final StreamProviderFamily<List<ProfileSnapshot>, int> profileHistoryProvider =
    StreamProvider.autoDispose.family<List<ProfileSnapshot>, int>((ref, id) {
      final repo = ref.watch(profileHistoryRepoProvider);
      return repo == null ? const Stream.empty() : repo.watch(id);
    });
