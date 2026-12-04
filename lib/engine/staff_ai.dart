import 'dart:math' as math;

import '../data/balance.dart';
import 'entities.dart';
import 'stations.dart';

/// Roles of hired workers in the shop.
enum StaffRole {
  cashier,
  helper, // Waiter / Runner / Helper
  chotu, // Alias for backward compatibility
}

/// Preferred duty specialization for Helper workers.
enum HelperDuty {
  runner, // Focuses on Chai kettle -> Counter restocking
  busboy, // Focuses on Dining table cleaning & tips -> Trash bin
}

typedef ChotuDuty = HelperDuty;

/// AI Task states for autonomous Helpers (Waiters).
enum HelperTaskState {
  idle,
  fetchingChai,
  deliveringChai,
  cleaningTable,
  dumpingTrash,
}

typedef ChotuTaskState = HelperTaskState;

/// Represents a hired worker (Cashier or Helper Waiter).
class StaffEntity {
  final int id;
  final String name;
  final StaffRole role;
  final Vector2 position;
  final Vector2 targetPosition;
  double angle; // Radians
  double speed;
  double radius;
  bool isMoving;
  double walkCycle;
  int carryCapacity;
  final List<ItemType> carriedItems;
  double wobbleAngle;

  // AI Task & duty tracking for Helpers
  HelperTaskState taskState;
  HelperDuty duty;
  int? assignedTableId;
  double stateTimer;
  bool isVip;

  StaffEntity({
    required this.id,
    required this.name,
    required this.role,
    required Vector2 startPosition,
    this.speed = GameBalance.workerBaseSpeed,
    this.radius = 18.0,
    this.carryCapacity = GameBalance.workerBaseCapacity,
    this.duty = HelperDuty.runner,
    this.assignedTableId,
    this.isVip = false,
  }) : position = startPosition.copy(),
       targetPosition = startPosition.copy(),
       angle = math.pi / 2, // Facing down
       isMoving = false,
       walkCycle = 0.0,
       carriedItems = [],
       wobbleAngle = 0.0,
       taskState = HelperTaskState.idle,
       stateTimer = 0.0;

  int get carriedCount => carriedItems.length;
  bool get isFull => carriedCount >= carryCapacity;

  bool addItem(ItemType item) {
    if (carriedCount < carryCapacity) {
      carriedItems.add(item);
      return true;
    }
    return false;
  }

  ItemType? removeItem() {
    if (carriedItems.isNotEmpty) {
      return carriedItems.removeLast();
    }
    return null;
  }

  /// Determines the effective navigation target to route cleanly around solid
  /// serving counters through open side corridors when moving between the
  /// kitchen and dining zones.
  ///
  /// [counters] is the list of solid counters for the CURRENT store layout
  /// (Store 1 has 1 counter, Store 2 has up to 2), so the pathing is fully
  /// data-driven and works for any future store geometry — no hardcoded
  /// coordinates.
  Vector2 getEffectiveTarget(List<ServingCounter> counters) {
    if (counters.isEmpty) return targetPosition;

    // Padded solid boxes around each counter. Padding ~= body radius so the
    // worker's body clears the corners without clipping through.
    // (Store 1: counter 450x720 300x56 -> box 280..620 / 674..766, exactly
    //  the historical hardcoded values, so Store 1 behavior is unchanged.)
    final padX = radius + 2.0;
    final padY = radius;

    double bandTop = double.infinity;
    double bandBottom = double.negativeInfinity;
    double unionLeft = double.infinity;
    double unionRight = double.negativeInfinity;
    var blocked = false;

    for (final c in counters) {
      final left = c.position.x - c.width / 2 - padX;
      final right = c.position.x + c.width / 2 + padX;
      final top = c.position.y - c.height / 2 - padY;
      final bottom = c.position.y + c.height / 2 + padY;

      if (top < bandTop) bandTop = top;
      if (bottom > bandBottom) bandBottom = bottom;
      if (left < unionLeft) unionLeft = left;
      if (right > unionRight) unionRight = right;

      if (!blocked &&
          _segmentHitsBox(
            position.x,
            position.y,
            targetPosition.x,
            targetPosition.y,
            left,
            top,
            right,
            bottom,
          )) {
        blocked = true;
      }
    }

    if (!blocked) return targetPosition;

    // Direct path intersects a counter — route through the nearest open side
    // corridor around the whole counter band (works for 1 or 2+ counters).
    final leftCorridorX = unionLeft - 50.0;
    final rightCorridorX = unionRight + 60.0;
    final northY = bandTop - 24.0;
    final southY = bandBottom + 4.0;
    final bandMid = (bandTop + bandBottom) / 2;

    final goingSouth = position.y < bandMid;

    final leftNorth = Vector2(leftCorridorX, northY);
    final leftSouth = Vector2(leftCorridorX, southY);
    final rightNorth = Vector2(rightCorridorX, northY);
    final rightSouth = Vector2(rightCorridorX, southY);

    final double distLeft;
    final double distRight;

    if (goingSouth) {
      distLeft = position.distanceTo(leftNorth) + leftSouth.distanceTo(targetPosition);
      distRight = position.distanceTo(rightNorth) + rightSouth.distanceTo(targetPosition);
    } else {
      distLeft = position.distanceTo(leftSouth) + leftNorth.distanceTo(targetPosition);
      distRight = position.distanceTo(rightSouth) + rightNorth.distanceTo(targetPosition);
    }

    final useRight = distRight < distLeft;

    if (useRight) {
      if (goingSouth) {
        if (position.y < northY || position.x < rightCorridorX - 30.0) {
          return rightNorth;
        } else if (position.y < southY) {
          return rightSouth;
        }
      } else {
        if (position.y > southY || position.x < rightCorridorX - 30.0) {
          return rightSouth;
        } else if (position.y > northY) {
          return rightNorth;
        }
      }
    } else {
      if (goingSouth) {
        if (position.y < northY || position.x > leftCorridorX + 30.0) {
          return leftNorth;
        } else if (position.y < southY) {
          return leftSouth;
        }
      } else {
        if (position.y > southY || position.x > leftCorridorX + 30.0) {
          return leftSouth;
        } else if (position.y > northY) {
          return leftNorth;
        }
      }
    }

    return targetPosition;
  }

  /// Exact Liang-Barsky segment vs axis-aligned box test (also catches
  /// corner clips the old midline-only test used to miss).
  bool _segmentHitsBox(
    double x1,
    double y1,
    double x2,
    double y2,
    double left,
    double top,
    double right,
    double bottom,
  ) {
    double t0 = 0.0;
    double t1 = 1.0;
    final dx = x2 - x1;
    final dy = y2 - y1;

    bool clip(double p, double q) {
      if (p.abs() < 1e-9) return q >= 0.0;
      final r = q / p;
      if (p < 0.0) {
        if (r > t1) return false;
        if (r > t0) t0 = r;
      } else {
        if (r < t0) return false;
        if (r < t1) t1 = r;
      }
      return true;
    }

    if (!clip(-dx, x1 - left)) return false;
    if (!clip(dx, right - x1)) return false;
    if (!clip(-dy, y1 - top)) return false;
    if (!clip(dy, bottom - y1)) return false;
    return t0 <= t1;
  }

  /// Updates movement towards targetPosition, routing cleanly around solid counters.
  /// [counters] = the current store's solid counters (data-driven layout).
  void updateMovement(double dt, List<ServingCounter> counters) {
    if (dt <= 0.0) return;

    final effectiveTarget = getEffectiveTarget(counters);
    final dist = position.distanceTo(effectiveTarget);
    final finalDist = position.distanceTo(targetPosition);
    final step = speed * dt;

    if (finalDist <= step || finalDist <= 3.0) {
      position.x = targetPosition.x;
      position.y = targetPosition.y;
      isMoving = false;
      walkCycle = 0.0;
      // Spring wobble back upright
      wobbleAngle += (0.0 - wobbleAngle) * math.min(1.0, dt * 8.0);
    } else {
      isMoving = true;
      final moveDist = math.max(0.0001, dist);
      final dx = effectiveTarget.x - position.x;
      final dy = effectiveTarget.y - position.y;

      final actualStep = math.min(step, moveDist);
      position.x += (dx / moveDist) * actualStep;
      position.y += (dy / moveDist) * actualStep;

      angle = math.atan2(dy, dx);
      walkCycle = (walkCycle + dt * 14.0) % (math.pi * 2);

      final targetWobble = math.sin(walkCycle) * 0.12;
      wobbleAngle += (targetWobble - wobbleAngle) * math.min(1.0, dt * 10.0);
    }
  }
}
