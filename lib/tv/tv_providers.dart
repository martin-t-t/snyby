import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repo/tv_repository.dart';
import '../providers.dart';
import 'catalog.dart';
import 'cinemeta.dart';
import 'tv_service.dart';

final tvRepoProvider =
    Provider<TvRepository>((ref) => TvRepository(ref.watch(repoProvider)));

/// Cinemeta over the network; tests override it with a fake.
final tvCatalogProvider = Provider<TvCatalog>((ref) => CinemetaCatalog());

final tvServiceProvider = Provider<TvService>((ref) => TvService(
    tv: ref.watch(tvRepoProvider), catalog: ref.watch(tvCatalogProvider)));
