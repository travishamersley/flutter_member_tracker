import 'package:flutter/material.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';

class ClubSwitcherActions extends StatelessWidget {
  final ClubController controller;

  const ClubSwitcherActions({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final authService = controller.authService;
    return ListenableBuilder(
      listenable: authService,
      builder: (context, _) {
        final activeClub = authService.activeClub;
        final hasMultiple = authService.hasMultipleClubs;
        final canSwitchRole = authService.canSwitchViewMode;

        if (!hasMultiple && !canSwitchRole) {
          return const SizedBox.shrink();
        }

        final isViewingAdmin = authService.isViewingAdminDashboard;

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasMultiple && activeClub != null)
              PopupMenuButton<String>(
                key: const Key('club_switcher_button'),
                tooltip: 'Switch Club',
                onSelected: (clubId) async {
                  await authService.selectClub(clubId);
                  await controller.reloadForActiveClub();
                },
                itemBuilder: (context) => authService.clubMemberships
                    .map(
                      (club) => PopupMenuItem<String>(
                        key: Key('club_switcher_item_${club.clubId}'),
                        value: club.clubId,
                        child: Row(
                          children: [
                            Icon(
                              club.clubId == activeClub.clubId
                                  ? Icons.check
                                  : Icons.sports_martial_arts,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    club.clubName,
                                    style: TextStyle(
                                      fontWeight:
                                          club.clubId == activeClub.clubId
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                    ),
                                  ),
                                  Text(
                                    club.roles.map((r) => r.name).join(', '),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.swap_horiz, size: 18),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          activeClub.clubName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, size: 18),
                    ],
                  ),
                ),
              ),
            if (canSwitchRole)
              TextButton.icon(
                key: const Key('role_view_switcher_button'),
                onPressed: () {
                  authService.setActiveViewMode(
                    isViewingAdmin
                        ? ClubViewMode.memberPortal
                        : ClubViewMode.adminDashboard,
                  );
                },
                icon: Icon(
                  isViewingAdmin
                      ? Icons.person_outline
                      : Icons.admin_panel_settings_outlined,
                  size: 18,
                ),
                label: Text(isViewingAdmin ? 'Member View' : 'Admin View'),
              ),
          ],
        );
      },
    );
  }
}
