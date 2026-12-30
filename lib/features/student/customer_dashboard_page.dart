import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../authentication/auth_page.dart';
import '../error_reports/error_report_pages.dart';
import '../profile/account_page.dart';
import '../messaging/messaging_pages.dart';
import '../messaging/messaging_repository.dart';
import '../orders/order_history_page.dart';
import '../reviews/review_models.dart';
import '../reviews/review_widgets.dart';
import '../../shared/widgets/dashboard_backdrop.dart';
import '../../shared/widgets/sliding_tab_bar.dart';
import 'data/customer_discovery_repository.dart';
import 'data/customer_menu_repository.dart';
import 'models/customer_discovery_models.dart';
import 'theme/what2eat_theme.dart';
import 'vendor_profile_page.dart';
import 'widgets/menu_status_badge.dart';

class CustomerDashboardPage extends StatefulWidget {
  const CustomerDashboardPage({
    super.key,
    required this.name,
    this.repository,
    this.messagingRepository,
    this.menuRepository,
  });

  final String name;
  final CustomerDiscoveryRepository? repository;
  final MessagingRepository? messagingRepository;
  final CustomerMenuRepository? menuRepository;

  @override
  State<CustomerDashboardPage> createState() => _CustomerDashboardPageState();
}

class _CustomerDashboardPageState extends State<CustomerDashboardPage> {
  late String _name = widget.name;
  late final CustomerDiscoveryRepository _repository;
  final TextEditingController _searchController = TextEditingController();

  bool _isLoading = true;
  String? _errorMessage;

  List<UniversityOption> _universities = [];
  List<VendorProfile> _allVendors = [];
  List<VendorProfile>? _searchResults;
  String? _selectedUniversityId;
  bool _hasInitializedUniversity = false;

  /// Selected bottom tab. Each tab's page is built the first time it is
  /// opened and then kept, so switching back keeps its state.
  int _tab = 0;
  final _openedTabs = <int>{0};
  String _searchQuery = '';
  Timer? _searchDebounce;
  int _searchRequestToken = 0;

  /// Meal date filter. Always set (starts on today) so sessions from different
  /// dates are never mixed.
  late DateTime _selectedDate = _today;

  /// Published menu sessions per vendor and date; null for offline sample data.
  MenuSessionsByVendor? _menuSessions;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? CustomerDiscoveryRepository();
    _loadData();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final data = await _repository.loadDiscoveryData();
      if (!mounted) return;
      setState(() {
        _universities = data.universities;
        _allVendors = data.vendors;
        _menuSessions = data.menuSessions;
        if (!_hasInitializedUniversity) {
          _selectedUniversityId = data.defaultUniversityId;
          _hasInitializedUniversity = true;
        }
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to load campus vendors. Please try again.';
        _isLoading = false;
      });
    }
  }

  Future<void> _logout(BuildContext context) async {
    await Supabase.instance.client.auth.signOut();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const AuthPage()),
      (route) => false,
    );
  }

  UniversityOption? get _selectedUniversity {
    final id = _selectedUniversityId;
    if (id == null) return null;
    for (final uni in _universities) {
      if (uni.id == id) return uni;
    }
    return null;
  }

  /// Approved vendors that serve the selected university, narrowed by search.
  /// "Other university" is a regular university row, so it filters the same
  /// way. With no university selected yet, nothing is shown.
  List<VendorProfile> get _filteredVendors {
    final uniId = _selectedUniversityId;
    if (uniId == null) return const [];
    final query = _searchQuery.trim().toLowerCase();
    final source = query.isNotEmpty && _searchResults != null
        ? _searchResults!
        : _allVendors;

    return source.where((vendor) {
      if (!vendor.universityIds.contains(uniId)) return false;
      if (query.isNotEmpty &&
          !vendor.businessName.toLowerCase().contains(query)) {
        return false;
      }
      // Only vendors with a published menu on the selected date.
      final menus = _menusFor(vendor);
      return menus != null
          ? menus.isNotEmpty
          : vendor.sessionsForDate(_selectedDate).isNotEmpty; // offline
    }).toList();
  }

  /// All of the vendor's published menus on [_selectedDate] (open, not open
  /// yet, or closed), in Breakfast → Supper order. `null` for offline sample
  /// data.
  List<MenuSessionWindow>? _menusFor(VendorProfile vendor) {
    final menus = _menuSessions;
    if (menus == null) return null;
    return [
      for (final menu in menus[vendor.id] ?? const <MenuSessionWindow>[])
        if (_isSameDay(menu.menuDate, _selectedDate)) menu,
    ]..sort((a, b) => a.session.sortOrder.compareTo(b.session.sortOrder));
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _formatDateShort(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${date.day} ${months[date.month - 1]}';
  }

  void _openVendorProfile(VendorProfile vendor) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VendorProfilePage(
          vendor: vendor,
          universities: _universities,
          initialDate: _selectedDate,
          menus: _menusFor(vendor),
          menuRepository: widget.menuRepository,
          messagingRepository: widget.messagingRepository,
        ),
      ),
    );
  }

  void _selectDate(DateTime date) => setState(() => _selectedDate = date);

  Future<void> _pickMealDate() async {
    final today = _today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isBefore(today) ? today : _selectedDate,
      firstDate: today,
      lastDate: today.add(
        const Duration(days: CustomerDiscoveryRepository.menuDaysAhead),
      ),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: What2EatTheme.forestGreen,
            onPrimary: Colors.white,
            surface: What2EatTheme.creamBackground,
            onSurface: What2EatTheme.darkGreenText,
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _selectedDate = picked);
  }

  void _onSearchChanged(String value) {
    setState(() {
      _searchQuery = value;
      if (value.trim().isEmpty) {
        _searchResults = null;
      }
    });
    _searchDebounce?.cancel();
    if (value.trim().isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      _runRemoteSearch();
    });
  }

  Future<void> _runRemoteSearch() async {
    final query = _searchQuery.trim();
    if (query.isEmpty) {
      if (mounted) setState(() => _searchResults = null);
      return;
    }
    final token = ++_searchRequestToken;
    try {
      final results = await _repository.searchVendors(
        universityId: _selectedUniversityId,
        query: query,
      );
      if (!mounted || token != _searchRequestToken || results == null) return;
      setState(() => _searchResults = results);
    } catch (_) {
      // Keep current filtered results if network search fails transiently.
    }
  }

  Future<void> _selectUniversity(String? universityId) async {
    if (_selectedUniversityId == universityId && _hasInitializedUniversity) {
      return;
    }
    setState(() {
      _selectedUniversityId = universityId;
      _hasInitializedUniversity = true;
      _searchResults = null;
    });
    if (_searchQuery.trim().isNotEmpty) {
      _runRemoteSearch();
    }
    try {
      await _repository.updateSelectedUniversity(universityId);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save university selection. Please try again.',
            ),
          ),
        );
    }
  }

  void _openUniversityPicker() {
    // "Other university" is a regular database row (listed last).
    final pickerOptions = _universities;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: What2EatTheme.creamBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select Your University',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: pickerOptions.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final uni = pickerOptions[index];
                      final isSelected = uni.id == _selectedUniversityId;
                      final codeLabel = uni.code.toUpperCase();
                      final nameLabel = uni.name;
                      return InkWell(
                        onTap: () {
                          Navigator.of(context).pop();
                          _selectUniversity(uni.id);
                        },
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? What2EatTheme.softSurfaceAlt
                                : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? What2EatTheme.forestGreen
                                  : What2EatTheme.border,
                              width: isSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? What2EatTheme.goldenYellow
                                      : What2EatTheme.softSurface,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  codeLabel,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: What2EatTheme.darkGreenText,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  nameLabel,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: What2EatTheme.darkGreenText,
                                  ),
                                ),
                              ),
                              if (isSelected)
                                const Icon(
                                  Icons.check_circle_rounded,
                                  color: What2EatTheme.forestGreen,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedUni = _selectedUniversity;
    final firstName = _name.trim().isEmpty
        ? 'there'
        : _name.trim().split(RegExp(r'\s+')).first;

    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      // Other tabs show their own title bar.
      appBar: _tab != 0
          ? null
          : AppBar(
              automaticallyImplyLeading: false,
              backgroundColor: What2EatTheme.creamBackground,
              surfaceTintColor: Colors.transparent,
              toolbarHeight: 72,
              titleSpacing: 16,
              elevation: 0,
              title: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: What2EatTheme.goldenYellow,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.ramen_dining_rounded,
                        size: 28,
                        color: What2EatTheme.darkGreenText,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'What2Eat',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: What2EatTheme.forestGreen,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                IconButton(
                  key: const ValueKey('report-problem'),
                  tooltip: 'Report a problem',
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => ErrorReportsPage(
                        reports: sampleErrorReports(vendor: false),
                      ),
                    ),
                  ),
                  icon: const Icon(
                    Icons.bug_report_outlined,
                    color: What2EatTheme.forestGreen,
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(
                    Icons.account_circle_outlined,
                    size: 28,
                    color: What2EatTheme.forestGreen,
                  ),
                  tooltip: 'Account options',
                  onSelected: (value) {
                    if (value == 'profile') {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AccountPage(
                            onUpdated: (profile) {
                              if (mounted) {
                                setState(() {
                                  _name = profile.displayName;
                                  if (profile.universityId == null ||
                                      _universities.any(
                                        (u) => u.id == profile.universityId,
                                      )) {
                                    _selectedUniversityId =
                                        profile.universityId;
                                    _hasInitializedUniversity = true;
                                  }
                                });
                              }
                            },
                          ),
                        ),
                      );
                    } else if (value == 'logout') {
                      _logout(context);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'profile',
                      child: Row(
                        children: [
                          Icon(Icons.person_outline, size: 20),
                          SizedBox(width: 12),
                          Text('Profile'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'logout',
                      child: Row(
                        children: [
                          Icon(Icons.logout, size: 20, color: Colors.redAccent),
                          SizedBox(width: 12),
                          Text(
                            'Logout',
                            style: TextStyle(color: Colors.redAccent),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
              ],
            ),
      body: IndexedStack(
        index: _tab,
        children: [
          CustomPaint(
            painter: DashboardBackdrop(),
            child: SizedBox.expand(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: What2EatTheme.forestGreen,
                      ),
                    )
                  : _errorMessage != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.cloud_off_outlined,
                              size: 44,
                              color: What2EatTheme.oliveAccent,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _errorMessage!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: What2EatTheme.darkGreenText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 14),
                            FilledButton(
                              onPressed: _loadData,
                              style: FilledButton.styleFrom(
                                backgroundColor: What2EatTheme.goldenYellow,
                                foregroundColor: What2EatTheme.darkGreenText,
                              ),
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => FocusScope.of(context).unfocus(),
                      child: RefreshIndicator(
                        color: What2EatTheme.forestGreen,
                        onRefresh: _loadData,
                        child: ListView(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(bottom: 24),
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    const TextSpan(
                                      text: 'Welcome back, ',
                                      style: TextStyle(
                                        fontSize: 22,
                                        color: What2EatTheme.mutedText,
                                        fontWeight: FontWeight.w400,
                                      ),
                                    ),
                                    TextSpan(
                                      text: '$firstName! 👋',
                                      style: const TextStyle(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w700,
                                        color: What2EatTheme.darkGreenText,
                                      ),
                                    ),
                                  ],
                                ),
                                style: const TextStyle(
                                  fontFamily: 'Roboto',
                                  fontSize: 22,
                                  height: 1.4,
                                ),
                              ),
                            ),
                            _buildUniversitySelector(selectedUni),
                            const SizedBox(height: 12),
                            _buildSearchField(),
                            const SizedBox(height: 12),
                            _buildMealDateFilter(),
                            const SizedBox(height: 18),
                            _buildVendorsList(),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          for (final (index, page) in [
            (
              1,
              () => const ComingSoonTab(
                title: 'Explore',
                icon: Icons.travel_explore_rounded,
                message:
                    'Explore is coming soon. For now, find vendors on Home.',
              ),
            ),
            (2, () => const OrderHistoryPage()),
            (3, () => MessagesPage(repository: widget.messagingRepository)),
            (
              4,
              () => const ComingSoonTab(
                title: 'Settings',
                icon: Icons.settings_outlined,
                message:
                    'Settings are coming soon. You can edit your profile '
                    'from the account button on Home.',
              ),
            ),
          ])
            _openedTabs.contains(index) ? page() : const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: KeyedSubtree(
        key: const ValueKey('customer-navigation'),
        child: SlidingTabBar(
          keyPrefix: 'customer',
          selected: _tab,
          onSelected: (index) => setState(() {
            _tab = index;
            _openedTabs.add(index);
          }),
          tabs: const [
            (label: 'Home', icon: Icons.home_outlined),
            (label: 'Explore', icon: Icons.search_rounded),
            (label: 'Orders', icon: Icons.inventory_2_outlined),
            (label: 'Messages', icon: Icons.chat_bubble_outline_rounded),
            (label: 'Settings', icon: Icons.settings_outlined),
          ],
        ),
      ),
    );
  }

  Widget _buildUniversitySelector(UniversityOption? selectedUni) {
    return InkWell(
      onTap: _openUniversityPicker,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: What2EatTheme.goldenYellow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE5B628)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.school_outlined,
                size: 20,
                color: What2EatTheme.forestGreen,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Delivering to campus',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: What2EatTheme.mutedText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    selectedUni != null
                        ? '${selectedUni.code.toUpperCase()} • ${selectedUni.name}'
                        : 'Select your university',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: What2EatTheme.darkGreenText,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: What2EatTheme.darkGreenText,
              size: 26,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      textInputAction: TextInputAction.search,
      onChanged: _onSearchChanged,
      onSubmitted: (_) {
        FocusScope.of(context).unfocus();
        _runRemoteSearch();
      },
      onTapOutside: (_) => FocusScope.of(context).unfocus(),
      decoration: InputDecoration(
        hintText: 'Search vendor',
        hintStyle: const TextStyle(fontSize: 14, color: What2EatTheme.hintText),
        prefixIcon: const Icon(
          Icons.search_rounded,
          color: What2EatTheme.forestGreen,
        ),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                onPressed: () {
                  _searchController.clear();
                  _onSearchChanged('');
                },
                icon: const Icon(Icons.close_rounded, size: 20),
              )
            : null,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: What2EatTheme.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: What2EatTheme.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(
            color: What2EatTheme.forestGreen,
            width: 1.5,
          ),
        ),
      ),
    );
  }

  Widget _buildMealDateFilter() {
    final today = _today;
    final tomorrow = today.add(const Duration(days: 1));
    final selected = _selectedDate;
    final isToday = _isSameDay(selected, today);
    final isTomorrow = _isSameDay(selected, tomorrow);
    final isCustom = !isToday && !isTomorrow;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Meal Date',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _DateFilterChip(
                key: const ValueKey('date-filter-today'),
                label: 'Today (${_formatDateShort(today)})',
                selected: isToday,
                onTap: () => _selectDate(today),
              ),
              const SizedBox(width: 8),
              _DateFilterChip(
                key: const ValueKey('date-filter-tomorrow'),
                label: 'Tomorrow (${_formatDateShort(tomorrow)})',
                selected: isTomorrow,
                onTap: () => _selectDate(tomorrow),
              ),
              const SizedBox(width: 8),
              _DateFilterChip(
                key: const ValueKey('date-filter-custom'),
                label: isCustom ? _formatDateShort(selected) : 'Pick date',
                icon: Icons.calendar_today_outlined,
                selected: isCustom,
                onTap: _pickMealDate,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVendorsList() {
    final vendors = _filteredVendors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Featured Vendors',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: What2EatTheme.darkGreenText,
                ),
              ),
            ),
            Text(
              '${vendors.length} found',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: What2EatTheme.subtleText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (vendors.isEmpty)
          _buildEmptyVendorsCard(
            _selectedUniversityId == null
                ? 'Select your university to see vendors that deliver to your campus.'
                : _searchQuery.trim().isNotEmpty
                ? 'No vendors at this university match "${_searchQuery.trim()}" with a menu on ${_formatDateShort(_selectedDate)}.'
                : 'No vendors have a menu on ${_formatDateShort(_selectedDate)}. Try another date.',
          )
        else
          for (final vendor in vendors)
            _VendorDiscoveryCard(
              key: ValueKey('customer-vendor-${vendor.id}'),
              vendor: vendor,
              menus: _menusFor(vendor),
              sampleSessions: vendor.sessionsForDate(_selectedDate),
              onTap: () => _openVendorProfile(vendor),
            ),
      ],
    );
  }

  Widget _buildEmptyVendorsCard(String message) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: What2EatTheme.border),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.storefront_outlined,
            size: 42,
            color: What2EatTheme.oliveAccent,
          ),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: What2EatTheme.mutedText,
            ),
          ),
        ],
      ),
    );
  }
}

/// Vendor summary card; tapping opens the vendor profile.
class _VendorDiscoveryCard extends StatelessWidget {
  const _VendorDiscoveryCard({
    super.key,
    required this.vendor,
    required this.menus,
    required this.sampleSessions,
    required this.onTap,
  });

  final VendorProfile vendor;

  /// The vendor's published menus on the selected date, each shown with its
  /// ordering status. `null` for offline sample data ([sampleSessions]).
  final List<MenuSessionWindow>? menus;
  final List<MealSession> sampleSessions;

  /// Opens the vendor profile.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: What2EatTheme.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: _buildContent()),
      ),
    );
  }

  Widget _buildContent() {
    return Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 52,
                height: 52,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: What2EatTheme.softSurfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: vendor.logoUrl?.isNotEmpty == true
                    ? Image.network(
                        vendor.logoUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const _VendorLogoFallback(),
                      )
                    : const _VendorLogoFallback(),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vendor.businessName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: What2EatTheme.darkGreenText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    // Same rating and review count as the vendor profile.
                    ListenableBuilder(
                      listenable: PreviewReviewStore.instance,
                      builder: (context, _) => RatingLabel(
                        key: ValueKey('vendor-rating-${vendor.id}'),
                        summary: VendorRatingSummary.of(
                          PreviewReviewStore.instance.reviewsFor(vendor.id),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            vendor.businessDescription,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              color: What2EatTheme.mutedText,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: menus == null
                ? [
                    for (final session in sampleSessions)
                      _sessionChip(session: session, status: null),
                  ]
                : [
                    for (final menu in menus!)
                      _sessionChip(
                        session: menu.session,
                        status: menu.statusAt(DateTime.now()),
                      ),
                  ],
          ),
        ],
      ),
    );
  }

  /// Display-only chip: session name plus its ordering status.
  Widget _sessionChip({
    required MealSession session,
    required MenuOrderStatus? status,
  }) {
    final colors = status == null ? null : menuStatusColors(status);
    final dimmed = status != null && status != MenuOrderStatus.open;
    return Container(
      key: ValueKey('vendor-${vendor.id}-session-${session.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors?.background ?? What2EatTheme.softSurfaceAlt,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            session.icon,
            size: 16,
            color: dimmed ? colors!.foreground : What2EatTheme.forestGreen,
          ),
          const SizedBox(width: 5),
          // Wraps inside the chip at large text sizes instead of overflowing.
          Flexible(
            child: Text(
              status == null
                  ? session.name
                  : '${session.name} · ${status.label}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors?.foreground ?? What2EatTheme.darkGreenText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DateFilterChip extends StatelessWidget {
  const _DateFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? What2EatTheme.goldenYellow : Colors.white,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected ? What2EatTheme.goldenYellow : What2EatTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: What2EatTheme.darkGreenText),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: What2EatTheme.darkGreenText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VendorLogoFallback extends StatelessWidget {
  const _VendorLogoFallback();

  @override
  Widget build(BuildContext context) => const Center(
    child: Icon(
      Icons.storefront_rounded,
      color: What2EatTheme.forestGreen,
      size: 28,
    ),
  );
}
