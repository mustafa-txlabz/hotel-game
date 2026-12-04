import 'dart:math' as math;

import '../data/balance.dart';
import 'entities.dart';
import 'stations.dart';

/// Customer behavioral state in the Dhaba ecosystem.
enum CustomerState {
  spawning, // Entering dhaba through front door, walking towards queue
  waitingInQueue, // Waiting in line in front of the serving counter
  beingServed, // Actively receiving food at the head of the queue
  waitingForTable, // Finished buying 1-3 cups, waiting near tables for a seat to free up
  walkingToTable, // Walking to assigned dining table to sit
  eating, // Sitting at dining table, eating/drinking
  leavingHappy, // Satisfied customer walking towards exit door
  leavingUnhappy, // Disappointed customer leaving due to unattended counter or table timeout
  despawned, // Left the dhaba floor, removed from simulation
}

/// Represents an individual customer with personality, order, and AI state.
class CustomerEntity {
  final int id;
  final Vector2 position;
  Vector2 targetPosition;
  double speed;
  double radius;
  double angle; // Facing angle in radians

  CustomerState state;
  int desiredChai;
  int receivedChai;
  int desiredParatha;
  int receivedParatha;
  int desiredTertiary;
  int receivedTertiary;

  // Background patience timer (only counts down when at front of queue without cashier)
  final double patienceTime;
  double patienceTimer;

  // Visual variation (0: Shalwar Kameez Blue, 1: Green, 2: Maroon, 3: Saffron)
  final int variant;
  double walkCycle;
  bool isMoving;

  // Dine-in table dining state (M5)
  DiningTable? assignedTable;
  TableSeat? assignedSeat;
  double eatTimer;
  double eatDuration;
  bool hasDinedIn;

  // Table waiting state (when tables are occupied for 1-3 cups orders)
  double tableWaitTimer;
  final double tableWaitDuration;

  // Whether customer is currently at 1st position (head of queue) at the counter
  bool isAtFrontOfQueue;

  // Door pathing data (set per-store by CustomerSystem at spawn time).
  // Defaults reproduce Store 1's original doorway (x 360-540, sidewalk 1245).
  final double doorX; // Door center X on the south wall
  final double sidewalkY; // Sidewalk Y just outside the door (entrance Y)
  final double floorBottomY; // Store floor bottom Y (sidewalk threshold)

  // Latched true once the customer reaches the doorway on the sidewalk, so the
  // diagonal walk through the door doesn't bounce back to the checkpoint.
  bool hasAlignedToDoor;

  bool get isAtFrontOfCounter =>
      isAtFrontOfQueue || state == CustomerState.beingServed;

  CustomerEntity({
    required this.id,
    required Vector2 startPosition,
    required this.targetPosition,
    this.speed = GameBalance.customerSpeed,
    this.radius = 18.0,
    int? desiredChai,
    int? desiredParatha,
    this.desiredTertiary = 0,
    ItemType desiredItem = ItemType.chai,
    int desiredCount = 1,
    this.patienceTime = GameBalance.customerPatienceTime,
    double? eatDuration,
    this.tableWaitDuration = GameBalance.customerTableWaitDuration,
    this.variant = 0,
    this.doorX = 450.0,
    this.sidewalkY = 1245.0,
    this.floorBottomY = 1200.0,
    this.hasAlignedToDoor = false,
  }) : position = startPosition.copy(),
       angle = -math.pi / 2, // Facing North (towards counter)
       state = CustomerState.spawning,
       patienceTimer = 0.0,
       walkCycle = 0.0,
       isMoving = false,
       eatTimer = 0.0,
       eatDuration = eatDuration ?? GameBalance.customerEatDuration,
       tableWaitTimer = 0.0,
       assignedTable = null,
       assignedSeat = null,
       hasDinedIn = false,
       isAtFrontOfQueue = false,
       receivedChai = 0,
       receivedParatha = 0,
       receivedTertiary = 0,
       desiredChai = desiredChai ?? (desiredItem == ItemType.paratha ? 0 : desiredCount),
       desiredParatha = desiredParatha ?? (desiredItem == ItemType.paratha ? desiredCount : 0);

  int get desiredCount => desiredChai + desiredParatha + desiredTertiary;
  int get receivedCount => receivedChai + receivedParatha + receivedTertiary;
  bool get isOrderComplete =>
      receivedChai >= desiredChai &&
      receivedParatha >= desiredParatha &&
      receivedTertiary >= desiredTertiary;

  bool get hasChai => desiredChai > 0;
  bool get hasParatha => desiredParatha > 0;
  bool get hasTertiary => desiredTertiary > 0;
  bool get isMixed =>
      (hasChai ? 1 : 0) + (hasParatha ? 1 : 0) + (hasTertiary ? 1 : 0) >= 2;

  int get remainingChai => math.max(0, desiredChai - receivedChai);
  int get remainingParatha => math.max(0, desiredParatha - receivedParatha);
  int get remainingTertiary => math.max(0, desiredTertiary - receivedTertiary);

  ItemType get desiredItem {
    if (remainingChai > 0) return ItemType.chai;
    if (remainingParatha > 0) return ItemType.paratha;
    if (remainingTertiary > 0) return ItemType.pizza;
    return ItemType.chai;
  }

  void receiveItem(ItemType item) {
    if (item == ItemType.pizza) {
      receivedTertiary++;
    } else if (item == ItemType.paratha || item == ItemType.fries) {
      receivedParatha++;
    } else {
      receivedChai++;
    }
  }

  bool get isLeaving =>
      state == CustomerState.leavingHappy ||
      state == CustomerState.leavingUnhappy;

  /// Progresses movement towards target position.
  void update(double dt) {
    if (dt <= 0.0) return;

    if (state == CustomerState.eating) {
      isMoving = false;
      walkCycle = 0.0;
      angle = assignedSeat?.facingAngle ?? -math.pi / 2;
      eatTimer += dt;
      return;
    }

    // Effective target for doorway pathfinding (door data is per-store)
    Vector2 effectiveTarget = targetPosition;
    if (position.y >= floorBottomY && targetPosition.y < floorBottomY) {
      // Entering from sidewalk: align with the doorway first, then latch so
      // the customer commits to the straight path in and never bounces back.
      if ((position.x - doorX).abs() <= 8.0) {
        hasAlignedToDoor = true;
      } else if (!hasAlignedToDoor) {
        effectiveTarget = Vector2(doorX, sidewalkY);
      }
    } else if (isLeaving && position.y < floorBottomY) {
      // Leaving from inside: first step through the doorway, then to the exit
      final doorCheckpoint = Vector2(doorX, floorBottomY + 20.0);
      if (position.distanceTo(doorCheckpoint) > 6.0) {
        effectiveTarget = doorCheckpoint;
      }
    }

    final dist = position.distanceTo(effectiveTarget);
    final step = speed * dt;
    if (dist <= step || dist <= 2.0) {
      position.x = effectiveTarget.x;
      position.y = effectiveTarget.y;

      if (effectiveTarget != targetPosition) {
        // Reached intermediate door checkpoint, continue next frame towards actual target
        return;
      }

      isMoving = false;
      walkCycle = 0.0;

      // When standing in queue facing the counter, face North (-pi/2)
      if (state == CustomerState.waitingInQueue ||
          state == CustomerState.beingServed) {
        angle = -math.pi / 2;
      } else if (state == CustomerState.waitingForTable) {
        angle = math.pi / 2; // Face South towards dining tables
      } else if (state == CustomerState.walkingToTable) {
        // Arrived at dining table seat! Transition to eating
        state = CustomerState.eating;
        eatTimer = 0.0;
        angle = assignedSeat?.facingAngle ?? -math.pi / 2;
        assignedSeat?.isSeated = true;
      }
    } else {
      isMoving = true;
      final dx = effectiveTarget.x - position.x;
      final dy = effectiveTarget.y - position.y;

      position.x += (dx / dist) * step;
      position.y += (dy / dist) * step;

      angle = math.atan2(dy, dx);
      walkCycle = (walkCycle + dt * 12.0) % (math.pi * 2);
    }
  }
}

/// Manages customer queue slot positions and line progression in front of counter.
class CustomerQueue {
  final List<CustomerEntity> customers = [];
  final Vector2 headPosition;
  final double spacing;
  final int maxCapacity;

  CustomerQueue({
    Vector2? headPosition,
    this.spacing = 46.0,
    this.maxCapacity = GameBalance.maxQueueCapacity,
  }) : headPosition = headPosition ?? Vector2(450.0, 782.0);

  bool get isFull => customers.length >= maxCapacity;
  bool get isEmpty => customers.isEmpty;
  int get count => customers.length;

  CustomerEntity? get head => customers.isNotEmpty ? customers.first : null;

  /// Computes world position for slot [index] in queue.
  Vector2 getSlotPosition(int index) {
    return Vector2(headPosition.x, headPosition.y + index * spacing);
  }

  /// Adds a customer to the back of the queue.
  bool enqueue(CustomerEntity customer) {
    if (isFull) return false;
    customers.add(customer);
    customer.targetPosition = getSlotPosition(customers.length - 1);
    return true;
  }

  /// Removes the served/departed customer from head of queue and advances everyone forward.
  CustomerEntity? dequeue() {
    if (customers.isEmpty) return null;
    final removed = customers.removeAt(0);
    updateQueuePositions();
    return removed;
  }

  /// Removes customer if present and advances queue.
  void removeCustomer(CustomerEntity customer) {
    if (customers.remove(customer)) {
      updateQueuePositions();
    }
  }

  /// Updates each customer's target position to match their new queue index.
  void updateQueuePositions() {
    for (int i = 0; i < customers.length; i++) {
      customers[i].targetPosition = getSlotPosition(i);
      // Reset patience timer if a new customer becomes head of queue
      if (i == 0 && customers[i].patienceTimer > 0.0) {
        customers[i].patienceTimer = 0.0;
      }
    }
  }
}

/// Orchestrates customer spawning, queue management, cashier service transactions,
/// dine-in eating, and despawning.
class CustomerSystem {
  final CustomerQueue queue;
  final List<CustomerEntity> activeCustomers;
  final Vector2 entrancePosition;

  /// Store floor bottom Y (south wall). Customers at/below this are on the
  /// sidewalk; doorway pathing uses it. Defaults to Store 1's 1200.0.
  final double floorBottomY;
  List<DiningTable> diningTables;

  double spawnInterval;
  double spawnTimer;
  int nextCustomerId;
  bool Function()? canOrderParatha;
  bool Function()? canOrderTertiary;
  ItemType primaryItemType = ItemType.chai;
  ItemType secondaryItemType = ItemType.paratha;
  ItemType? tertiaryItemType;
  CustomerQueue? queue2;

  // Event callbacks
  void Function(CustomerEntity, ItemType)? onCustomerServed;
  void Function(CustomerEntity)? onCustomerLeftUnhappy;
  void Function(CustomerEntity)? onCustomerCrowdedOut;
  void Function(CustomerEntity)? onCustomerSpawned;
  void Function(CustomerEntity, DiningTable)? onCustomerDinedIn;
  void Function(CustomerEntity, DiningTable)? onCustomerFinishedEating;
  void Function(CustomerEntity)? onCustomerTableTimeout;

  CustomerSystem({
    CustomerQueue? queue,
    Vector2? entrancePosition,
    List<DiningTable>? tables,
    this.floorBottomY = 1200.0,
    this.spawnInterval = GameBalance.customerSpawnInterval,
  }) : queue = queue ?? CustomerQueue(),
       entrancePosition = entrancePosition ?? Vector2(450.0, 1245.0),
       diningTables = tables ?? [],
       activeCustomers = [],
       spawnTimer = 0.0,
       nextCustomerId = 1;

  /// Sets up a customer to depart the store and path along the sidewalk to exit.
  void _setCustomerLeaving(CustomerEntity customer, CustomerState leavingState) {
    customer.state = leavingState;
    // Left exit stays off-screen at x -70; right exit scales with store width
    // (Store 1: 450*2+70 = 970, Store 2: 640*2+70 = 1350 > despawn threshold).
    final exitX =
        (customer.id % 2 == 0) ? -70.0 : (entrancePosition.x * 2 + 70.0);
    customer.targetPosition = entrancePosition.y >= 1200.0
        ? Vector2(exitX, entrancePosition.y)
        : entrancePosition.copy();
  }

  /// Determines order item count (1 to 10):
  /// - 65% of orders: 1 to 3 items (eligible for Dine-In table!)
  /// - 25% of orders: 4 to 6 items (takeaway)
  /// - 10% of orders: 7 to 10 items (bulk takeaway)
  int _determineOrderCount() {
    final rng = math.Random().nextDouble();
    if (rng < 0.65) {
      return 1 + math.Random().nextInt(3); // 1, 2, or 3
    } else if (rng < 0.90) {
      return 4 + math.Random().nextInt(3); // 4, 5, or 6
    } else {
      return 7 + math.Random().nextInt(4); // 7, 8, 9, or 10
    }
  }

  /// Spawns a new customer on the sidewalk footpath (left or right side) and enqueues them.
  CustomerEntity? spawnCustomer({
    ItemType? item,
    int count = 1,
    int? desiredChai,
    int? desiredParatha,
    int desiredTertiary = 0,
    CustomerQueue? targetQueue,
  }) {
    final q = targetQueue ?? queue;
    if (q.isFull) return null;

    final slotTarget = q.getSlotPosition(q.count);
    final isLeft = (nextCustomerId % 2 == 0);
    final sidewalkSpawnX = isLeft ? -50.0 : (entrancePosition.x * 2 + 50.0);

    final startPos = entrancePosition.y >= 1200.0
        ? Vector2(sidewalkSpawnX, entrancePosition.y)
        : entrancePosition.copy();

    final customer = CustomerEntity(
      id: nextCustomerId++,
      startPosition: startPos,
      targetPosition: slotTarget,
      desiredItem: item ?? primaryItemType,
      desiredCount: count,
      desiredChai: desiredChai,
      desiredParatha: desiredParatha,
      desiredTertiary: desiredTertiary,
      variant: (nextCustomerId) % 4,
      doorX: entrancePosition.x,
      sidewalkY: entrancePosition.y,
      floorBottomY: floorBottomY,
    );

    activeCustomers.add(customer);
    q.enqueue(customer);
    onCustomerSpawned?.call(customer);
    return customer;
  }

  /// Spawns a customer when the queue is full who observes the crowd and leaves unhappy.
  CustomerEntity? spawnCrowdedCustomer() {
    final isLeft = (nextCustomerId % 2 == 0);
    final sidewalkSpawnX = isLeft ? -50.0 : (entrancePosition.x * 2 + 50.0);
    final startPos = entrancePosition.y >= 1200.0
        ? Vector2(sidewalkSpawnX, entrancePosition.y)
        : entrancePosition.copy();

    final customer = CustomerEntity(
      id: nextCustomerId++,
      startPosition: startPos,
      // Just inside the doorway so they see the crowd, react, and turn back
      targetPosition: Vector2(
        entrancePosition.x,
        floorBottomY - 40.0,
      ),
      desiredItem: ItemType.chai,
      desiredCount: 1,
      variant: (nextCustomerId) % 4,
      doorX: entrancePosition.x,
      sidewalkY: entrancePosition.y,
      floorBottomY: floorBottomY,
    );

    activeCustomers.add(customer);
    onCustomerCrowdedOut?.call(customer);
    return customer;
  }

  /// Main simulation tick for Customer AI.
  void update(double dt, ServingCounter counter, {ServingCounter? counter2}) {
    if (dt <= 0.0) return;

    // Pick shortest available queue when Dual Counter is unlocked
    final useQueue2 = queue2 != null &&
        counter2 != null &&
        counter2.isUnlocked &&
        !queue2!.isFull &&
        (queue.isFull || queue2!.count < queue.count);
    final spawnTargetQueue = useQueue2 ? queue2! : queue;

    // 1. Spawning
    spawnTimer += dt;
    if (!spawnTargetQueue.isFull) {
      if (spawnTimer >= spawnInterval) {
        spawnTimer = 0.0;
        final allowSecondary = canOrderParatha?.call() ?? false;
        final allowTertiary =
            tertiaryItemType != null && (canOrderTertiary?.call() ?? false);

        if (!allowSecondary && !allowTertiary) {
          final orderCount = _determineOrderCount();
          spawnCustomer(
            item: primaryItemType,
            count: orderCount,
            targetQueue: spawnTargetQueue,
          );
        } else {
          final rng = math.Random().nextDouble();
          if (rng < 0.35) {
            // Primary only (Chai in Store 1, Burger in Store 2)
            final orderCount = _determineOrderCount();
            spawnCustomer(
              desiredChai: orderCount,
              desiredParatha: 0,
              targetQueue: spawnTargetQueue,
            );
          } else if (rng < 0.65 && allowSecondary) {
            // Secondary only (Paratha in Store 1, Fries in Store 2)
            final pCount = (math.Random().nextDouble() < 0.70)
                ? 1 + math.Random().nextInt(3)
                : 4 + math.Random().nextInt(3);
            spawnCustomer(
              desiredChai: 0,
              desiredParatha: pCount,
              targetQueue: spawnTargetQueue,
            );
          } else if (allowTertiary && rng < 0.82) {
            // Tertiary only (Pizza in Store 2)
            final tCount = 1 + math.Random().nextInt(2);
            spawnCustomer(
              desiredChai: 0,
              desiredParatha: 0,
              desiredTertiary: tCount,
              targetQueue: spawnTargetQueue,
            );
          } else {
            // Mixed Combo!
            final isDineIn = math.Random().nextDouble() < 0.75;
            final c = isDineIn
                ? 1 + math.Random().nextInt(2)
                : 2 + math.Random().nextInt(3);
            final p = allowSecondary
                ? (isDineIn ? 1 + math.Random().nextInt(2) : 1 + math.Random().nextInt(3))
                : 0;
            final t = allowTertiary ? 1 : 0;
            spawnCustomer(
              desiredChai: c,
              desiredParatha: p,
              desiredTertiary: t,
              targetQueue: spawnTargetQueue,
            );
          }
        }
      }
    } else {
      // Queue is full: customers occasionally arrive, see the crowd, and turn away
      if (spawnTimer >= spawnInterval * 1.6) {
        spawnTimer = 0.0;
        spawnCrowdedCustomer();
      }
    }

    // 2. Update movement and dining for all active customers
    for (final customer in activeCustomers) {
      customer.update(dt);

      // Transition to waitingInQueue when reached destination slot, or leavingUnhappy if crowded out
      if (customer.state == CustomerState.spawning && !customer.isMoving) {
        final joinedQueue = queue.customers.contains(customer) ||
            (queue2?.customers.contains(customer) ?? false);
        if (joinedQueue) {
          customer.state = CustomerState.waitingInQueue;
        } else {
          _setCustomerLeaving(customer, CustomerState.leavingUnhappy);
          onCustomerLeftUnhappy?.call(customer);
        }
      }

      // Handle customer waiting for a table to free up (2.5s wait)
      if (customer.state == CustomerState.waitingForTable) {
        TableSeat? freeSeat;
        DiningTable? freeTable;
        for (final table in diningTables) {
          if (table.isUnlocked) {
            final seat = table.firstAvailableSeat;
            if (seat != null) {
              freeSeat = seat;
              freeTable = table;
              break;
            }
          }
        }

        if (freeSeat != null && freeTable != null) {
          // Table seat opened up! Claim it and walk over
          freeSeat.isOccupied = true;
          freeSeat.isSeated = false;
          freeSeat.mealHasChai = customer.hasChai;
          freeSeat.mealHasParatha = customer.hasParatha;
          customer.assignedTable = freeTable;
          customer.assignedSeat = freeSeat;
          customer.eatDuration = 2.0 + (customer.receivedCount * 1.2);
          customer.state = CustomerState.walkingToTable;
          customer.targetPosition = freeSeat.position.copy();
          onCustomerDinedIn?.call(customer, freeTable);
        } else {
          customer.tableWaitTimer += dt;
          if (customer.tableWaitTimer >= customer.tableWaitDuration) {
            // Waited 2.5s and still no table: throw away food, get angry, and leave!
            _setCustomerLeaving(customer, CustomerState.leavingUnhappy);
            onCustomerTableTimeout?.call(customer);
            onCustomerLeftUnhappy?.call(customer);
          }
        }
      }

      // Check dine-in eating duration completion
      if (customer.state == CustomerState.eating) {
        if (customer.eatTimer >= customer.eatDuration) {
          final table = customer.assignedTable;
          final seat = customer.assignedSeat;
          if (seat != null) {
            seat.isOccupied = false;
            seat.isSeated = false;
            seat.hasDirtyTray = true;
            // Mixed combo customer leaves bigger tip! (+20 VIP Lounge table bonus!)
            final vipBonus = (table?.isVipTable == true) ? 20.0 : 0.0;
            if (customer.isMixed) {
              seat.cashTip = GameBalance.dineInTipMixed + vipBonus;
            } else if (customer.hasParatha) {
              seat.cashTip = GameBalance.dineInTipParatha + vipBonus;
            } else {
              seat.cashTip = GameBalance.dineInTip + vipBonus;
            }
          }
          if (table != null) {
            onCustomerFinishedEating?.call(customer, table);
          }
          customer.assignedSeat = null;
          customer.assignedTable = null;
          customer.hasDinedIn = true;
          _setCustomerLeaving(customer, CustomerState.leavingHappy);
        }
      }
    }

    // Reset front-of-queue flags for all customers
    for (final c in activeCustomers) {
      c.isAtFrontOfQueue = false;
    }

    // 3. Service transaction & patience check at head of queue(s)
    _processQueueAtCounter(dt, queue, counter);
    if (queue2 != null && counter2 != null && counter2.isUnlocked) {
      _processQueueAtCounter(dt, queue2!, counter2);
    }

    // 4. Despawn customers when they reach the entrance / sidewalk exit
    final toRemove = <CustomerEntity>[];
    for (final customer in activeCustomers) {
      if (customer.isLeaving) {
        final distToExit = customer.position.distanceTo(entrancePosition);
        final isOffSidewalk =
            customer.position.x <= -40.0 ||
            customer.position.x >= (entrancePosition.x * 2 + 40.0);
        final isAtEntranceDirect =
            customer.targetPosition.x == entrancePosition.x &&
            distToExit < 24.0;

        if (isOffSidewalk || isAtEntranceDirect) {
          customer.state = CustomerState.despawned;
          toRemove.add(customer);
        }
      }
    }

    activeCustomers.removeWhere((c) => toRemove.contains(c));
  }

  void _processQueueAtCounter(
    double dt,
    CustomerQueue q,
    ServingCounter c,
  ) {
    final headCustomer = q.head;
    if (headCustomer == null) return;

    final slot0Pos = q.getSlotPosition(0);
    final isAtFront = headCustomer.position.distanceTo(slot0Pos) < 22.0;

    if (!isAtFront || headCustomer.isLeaving) return;

    headCustomer.isAtFrontOfQueue = true;

    bool wasServed = false;
    if (c.isCashierPresent && c.totalFoodCount > 0) {
      if (headCustomer.state != CustomerState.beingServed) {
        headCustomer.state = CustomerState.beingServed;
        c.triggerService();
      }

      if (c.canServe()) {
        ItemType? toServe;
        if (headCustomer.remainingChai > 0 && c.hasFoodItem(primaryItemType)) {
          toServe = primaryItemType;
        } else if (headCustomer.remainingParatha > 0 &&
            c.hasFoodItem(secondaryItemType)) {
          toServe = secondaryItemType;
        } else if (headCustomer.remainingTertiary > 0 &&
            tertiaryItemType != null &&
            c.hasFoodItem(tertiaryItemType!)) {
          toServe = tertiaryItemType;
        }

        if (toServe != null) {
          final served = c.takeFoodItem(toServe);
          if (served != null) {
            wasServed = true;
            headCustomer.patienceTimer = 0.0;
            c.addCashBundle();
            headCustomer.receiveItem(served);
            onCustomerServed?.call(headCustomer, served);

            if (headCustomer.isOrderComplete) {
              final hasUnlockedTables = diningTables.any((t) => t.isUnlocked);
              final wantsDineIn = hasUnlockedTables &&
                  headCustomer.desiredChai <= GameBalance.maxDineInOrderItems &&
                  headCustomer.desiredParatha <= GameBalance.maxDineInOrderItems &&
                  headCustomer.desiredTertiary <= GameBalance.maxDineInOrderItems;

              if (wantsDineIn) {
                TableSeat? targetSeat;
                DiningTable? targetTable;
                for (final table in diningTables) {
                  if (table.isUnlocked) {
                    final freeSeat = table.firstAvailableSeat;
                    if (freeSeat != null) {
                      targetSeat = freeSeat;
                      targetTable = table;
                      break;
                    }
                  }
                }

                if (targetSeat != null && targetTable != null) {
                  targetSeat.isOccupied = true;
                  targetSeat.isSeated = false;
                  targetSeat.mealHasChai = headCustomer.hasChai;
                  targetSeat.mealHasParatha =
                      headCustomer.hasParatha || headCustomer.hasTertiary;
                  headCustomer.assignedTable = targetTable;
                  headCustomer.assignedSeat = targetSeat;
                  headCustomer.eatDuration = 2.0 + (headCustomer.receivedCount * 1.2);
                  headCustomer.state = CustomerState.walkingToTable;
                  headCustomer.targetPosition = targetSeat.position.copy();
                  q.dequeue();
                  onCustomerDinedIn?.call(headCustomer, targetTable);
                } else {
                  // Wait beside this queue's own line, spaced clear of it so
                  // diners never cluster on top of the queue (Store 1: 450±180
                  // = 270/630, Store 2: queue 310→130/490, queue2 680→500/860).
                  final isLeft = (headCustomer.id % 2 == 0);
                  final sideX = q.headPosition.x + (isLeft ? -180.0 : 180.0);
                  final offsetX = ((headCustomer.id % 3) - 1) * 20.0;
                  headCustomer.targetPosition = Vector2(sideX + offsetX, 860.0);
                  headCustomer.state = CustomerState.waitingForTable;
                  headCustomer.tableWaitTimer = 0.0;
                  q.dequeue();
                }
              } else {
                _setCustomerLeaving(headCustomer, CustomerState.leavingHappy);
                q.dequeue();
              }
            } else {
              c.triggerService();
            }
          }
        }
      }
    } else if (!c.isCashierPresent || c.totalFoodCount == 0) {
      headCustomer.state = CustomerState.waitingInQueue;
    }

    if (!wasServed && !headCustomer.isLeaving) {
      headCustomer.patienceTimer += dt;
      if (headCustomer.patienceTimer >= headCustomer.patienceTime) {
        _setCustomerLeaving(headCustomer, CustomerState.leavingUnhappy);
        q.dequeue();
        onCustomerLeftUnhappy?.call(headCustomer);
      }
    }
  }
}
