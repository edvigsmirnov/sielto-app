import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/members/member_actions.dart';
import 'package:sielto/features/sync/sync_controller.dart';

/// Takes a Space away from this device. The open Space is closed first.
class SpaceActions extends Notifier<void> {
  @override
  void build() {}

  /// Deletes a shared Space on the server too, for every member.
  Future<CloudResult> delete(Space space) => _closedWhile(space, () async {
    if (space.storageMode == StorageMode.cloud) {
      return ref.read(syncProvider.notifier).deleteEverywhere(space.id);
    }
    await _spaces.deleteForever(space.id);
    return CloudResult.done;
  });

  /// [newOwnerId] takes over the Space first; the owner has to name one.
  Future<CloudResult> leave(Space space, {String? newOwnerId}) async {
    final MemberActions members = ref.read(memberActionsProvider.notifier);
    if (newOwnerId != null &&
        !await members.transferOwnership(space.id, newOwnerId)) {
      return CloudResult.noNetwork;
    }
    return _closedWhile(
      space,
      () async => await members.leaveSpace(space.id)
          ? CloudResult.done
          : CloudResult.noNetwork,
    );
  }

  Future<void> archive(Space space) async {
    await _spaces.setArchived(space.id, isArchived: true);
    if (_isOpen(space)) await _current.select(null);
  }

  SpaceRepository get _spaces => ref.read(repositoriesProvider).spaces;

  CurrentSpaceIdController get _current =>
      ref.read(currentSpaceIdProvider.notifier);

  bool _isOpen(Space space) => ref.read(currentSpaceIdProvider) == space.id;

  /// Closes [space] while [action] runs; reopens it if [action] fails.
  Future<CloudResult> _closedWhile(
    Space space,
    Future<CloudResult> Function() action,
  ) async {
    final bool wasOpen = _isOpen(space);
    if (wasOpen) await _current.select(null);
    final CloudResult result = await action();
    if (result != CloudResult.done && wasOpen) await _current.select(space.id);
    return result;
  }
}

final NotifierProvider<SpaceActions, void> spaceActionsProvider =
    NotifierProvider<SpaceActions, void>(SpaceActions.new);
