import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../config/app_colors.dart';
import '../../config/app_constants.dart';
import '../../models/search_result.dart';
import '../../providers/search_provider.dart';
import '../../widgets/common/app_card.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchCategory {
  final String id;
  final String label;
  final IconData icon;

  const _SearchCategory(this.id, this.label, this.icon);
}

class _SearchScreenState extends ConsumerState<SearchScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  late final AnimationController _pulseController;
  late final Animation<double> _pulseScale;
  late final Animation<double> _glowOpacity;

  static const _categories = [
    _SearchCategory('classroom', 'Classrooms', Icons.co_present_outlined),
    _SearchCategory('lab', 'Labs', Icons.computer_outlined),
    _SearchCategory('office', 'Offices', Icons.work_outline),
    _SearchCategory('professor', 'Professors', Icons.person_search_outlined),
  ];

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    final curve = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOut,
    );
    _pulseScale = Tween<double>(begin: 0.96, end: 1.04).animate(curve);
    _glowOpacity = Tween<double>(begin: 0.10, end: 0.24).animate(curve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _pulseController.stop();
      _pulseController.value = 0.5;
    } else if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _debounce?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  void _runSearch() {
    final category = ref.read(searchProvider).category;
    ref.read(searchProvider.notifier).search(
          _controller.text,
          category: category,
        );
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _runSearch);
  }

  void _selectCategory(String? category) {
    _debounce?.cancel();
    ref.read(searchProvider.notifier).selectCategory(category);
    setState(() {});
    _runSearch();
  }

  Future<void> _openCategoryPicker() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        final current = ref.read(searchProvider).category;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Filter Results',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: current == null
                        ? AppColors.accent.withValues(alpha: 0.2)
                        : AppColors.primaryLight,
                    child: Icon(
                      Icons.all_inclusive,
                      color: current == null
                          ? AppColors.accentDark
                          : AppColors.primary,
                    ),
                  ),
                  title: Text(
                    'All Results',
                    style: TextStyle(
                      fontWeight:
                          current == null ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                  trailing: current == null
                      ? const Icon(Icons.check_circle, color: AppColors.accent)
                      : null,
                  onTap: () => Navigator.pop(context, '__all__'),
                ),
                ..._categories.map((category) {
                  final isSelected = current == category.id;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: isSelected
                          ? AppColors.accent.withValues(alpha: 0.2)
                          : AppColors.primaryLight,
                      child: Icon(
                        category.icon,
                        color: isSelected
                            ? AppColors.accentDark
                            : AppColors.primary,
                      ),
                    ),
                    title: Text(
                      category.label,
                      style: TextStyle(
                        fontWeight:
                            isSelected ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                    trailing: isSelected
                        ? const Icon(Icons.check_circle,
                            color: AppColors.accent)
                        : null,
                    onTap: () => Navigator.pop(context, category.id),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted) return;
    if (selected == '__all__') {
      _selectCategory(null);
    } else if (selected != null) {
      _selectCategory(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(searchProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSearchBar(state.category),
            _buildCategoryPills(state.category),
            _buildSectionTitle(state),
            Expanded(child: _buildBody(state)),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryPills(String? selectedCategory) {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(
          AppConstants.screenPadding,
          0,
          AppConstants.screenPadding,
          8,
        ),
        itemCount: _categories.length,
        separatorBuilder: (_, __) =>
            const SizedBox(width: AppConstants.itemGap),
        itemBuilder: (context, i) {
          final category = _categories[i];
          final selected = selectedCategory == category.id;
          return _CategoryPill(
            label: category.label,
            icon: category.icon,
            selected: selected,
            onTap: () => _selectCategory(selected ? null : category.id),
          );
        },
      ),
    );
  }

  Widget _buildSearchBar(String? selectedCategory) {
    final enabled = selectedCategory != null;
    final category = selectedCategory == null
        ? null
        : _categories.firstWhere((category) => category.id == selectedCategory);
    final categoryLabel = category?.label.toLowerCase();

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.screenPadding,
        4,
        AppConstants.screenPadding,
        8,
      ),
      child: AppCard(
        padding: EdgeInsets.zero,
        color: AppColors.white,
        radius: 22,
        shadow: AppColors.e2,
        child: SizedBox(
          height: 56,
          child: TextField(
            controller: _controller,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              hintText: enabled
                  ? 'Search in $categoryLabel or leave empty to browse'
                  : 'Search anything on campus',
              prefixIcon: const Icon(
                Icons.search,
                color: AppColors.textLight,
                size: 25,
              ),
              hintStyle: const TextStyle(
                color: AppColors.textLight,
                fontSize: 15,
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 17),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_controller.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _controller.clear();
                        _runSearch();
                        setState(() {});
                      },
                    ),
                  IconButton(
                    tooltip: 'Choose category',
                    icon: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(
                          category?.icon ?? Icons.tune,
                          color: enabled
                              ? AppColors.primary
                              : AppColors.textSecondary,
                        ),
                        if (enabled)
                          const Positioned(
                            right: -2,
                            top: -2,
                            child: Icon(
                              Icons.check_circle,
                              size: 10,
                              color: AppColors.primary,
                            ),
                          ),
                      ],
                    ),
                    onPressed: _openCategoryPicker,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTitle(SearchState state) {
    final category = state.category;
    if (state.query.trim().isEmpty && category == null) {
      return const SizedBox.shrink();
    }

    final label = category == null
        ? 'results'
        : _categories.firstWhere((c) => c.id == category).label;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.screenPadding,
        vertical: 2,
      ),
      child: Text(
        state.isLoading
            ? 'Searching...'
            : '${state.results.length} $label found',
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildBody(SearchState state) {
    if (state.query.trim().isEmpty && state.category == null) {
      return _buildStartSearching();
    }

    if (state.isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (state.error != null) return _buildErrorState(state.error!);

    if (state.results.isEmpty) return _buildNoResults();

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.screenPadding,
        8,
        AppConstants.screenPadding,
        16,
      ),
      itemCount: state.results.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        return _ResultCard(result: state.results[index]);
      },
    );
  }

  Widget _buildStartSearching() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        child: _SearchEmptyState(
          icon: Icons.travel_explore,
          title: 'Search anything on campus',
          subtitle: 'Find rooms, labs, offices, and professors from one place.',
          pulseAnimation: _pulseController,
          scale: _pulseScale,
          glowOpacity: _glowOpacity,
        ),
      ),
    );
  }

  Widget _buildNoResults() {
    return Center(
      child: _SearchEmptyState(
        icon: Icons.search_off,
        title: 'No results found',
        subtitle: 'Try a room number, professor name, or another category.',
        pulseAnimation: _pulseController,
        scale: _pulseScale,
        glowOpacity: _glowOpacity,
      ),
    );
  }

  Widget _buildErrorState(String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 80, color: AppColors.error),
            const SizedBox(height: 16),
            const Text(
              'Something went wrong',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              error,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _runSearch,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.white : AppColors.primary;
    return Material(
      color: selected ? AppColors.primary : AppColors.white,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: selected ? AppColors.white : AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Animation<double> pulseAnimation;
  final Animation<double> scale;
  final Animation<double> glowOpacity;

  const _SearchEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.pulseAnimation,
    required this.scale,
    required this.glowOpacity,
  });

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: pulseAnimation,
              builder: (context, child) => Transform.scale(
                scale: scale.value,
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(
                      alpha: glowOpacity.value,
                    ),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: child,
                ),
              ),
              child: Container(
                width: 68,
                height: 68,
                decoration: const BoxDecoration(
                  color: AppColors.cardMint,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: AppColors.primary, size: 32),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final SearchResult result;

  const _ResultCard({required this.result});

  @override
  Widget build(BuildContext context) {
    final isRoom = result.type == SearchResultType.room;
    final icon = isRoom ? _roomIcon(result.room!.type) : Icons.person;
    final iconColor = isRoom ? AppColors.primary : AppColors.accent;

    return AppCard(
      padding: EdgeInsets.zero,
      onTap: () {
        if (result.type == SearchResultType.room) {
          context.push('/room', extra: result.room);
        } else {
          context.push('/professor', extra: result.professor);
        }
      },
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: iconColor, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    result.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    result.displaySubtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.textLight),
          ],
        ),
      ),
    );
  }

  IconData _roomIcon(String type) {
    switch (type) {
      case 'lab':
        return Icons.computer_outlined;
      case 'office':
        return Icons.work_outline;
      case 'bathroom':
        return Icons.wc_outlined;
      default:
        return Icons.meeting_room_outlined;
    }
  }
}
