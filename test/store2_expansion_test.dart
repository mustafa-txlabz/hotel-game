import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chai_dhaba_empire/data/balance.dart';
import 'package:chai_dhaba_empire/data/progression_config.dart';
import 'package:chai_dhaba_empire/engine/customer_ai.dart';
import 'package:chai_dhaba_empire/engine/game_world.dart';
import 'package:chai_dhaba_empire/engine/stations.dart';
import 'package:chai_dhaba_empire/services/ads_service.dart';
import 'package:chai_dhaba_empire/state/game_controller.dart';
import 'package:chai_dhaba_empire/ui/screens/city_map_screen.dart';

void main() {
  group('M14: Store 2 (Desi Fast Food Corner) Engine Tests', () {
    test('Store 2 initializes larger 1280x1440 multi-room arena, 4 Fast Food stations (no Chai), and Dual Counter', () {
      final world = GameWorld(config: StoreProgressionConfig.store2);

      expect(world.isStore2, isTrue);
      expect(world.worldWidth, 1280.0);
      expect(world.worldHeight, 1440.0);

      // Fast Food items only (Burger, Fries, Pizza — NO Chai!)
      expect(world.primaryItemType, ItemType.burger);
      expect(world.secondaryItemType, ItemType.fries);
      expect(world.tertiaryItemType, ItemType.pizza);
      expect(world.chaiStation.itemType, ItemType.burger);
      expect(world.parathaStation.itemType, ItemType.fries);

      // Extra stations: Pizza Oven + Burger Grill #2 (double burger production!)
      expect(world.extraStations.length, 2);
      expect(world.extraStations[0].id, 'pizza_oven');
      expect(world.extraStations[0].itemType, ItemType.pizza);
      expect(world.extraStations[1].id, 'burger_grill_2');
      expect(world.extraStations[1].itemType, ItemType.burger);

      // Dual Serving Counters
      expect(world.counter.isUnlocked, isTrue);
      expect(world.counter2, isNotNull);
      expect(world.counter2!.isUnlocked, isFalse);

      // 4 tables: 2 Main Dining Hall + 2 VIP Lounge
      expect(world.diningTables.length, 4);
      expect(world.diningTables[0].isVipTable, isFalse);
      expect(world.diningTables[1].isVipTable, isFalse);
      expect(world.diningTables[2].isVipTable, isTrue);
      expect(world.diningTables[3].isVipTable, isTrue);

      // Ground pads for Fries, Pizza, Grill #2, Counter #2, and VIP Tables
      expect(
        world.groundPads.firstWhere((p) => p.id == 'paratha_station_pad').title,
        'FRIES FRYER',
      );
      expect(world.groundPads.any((p) => p.id == 'pizza_oven_pad'), isTrue);
      expect(world.groundPads.any((p) => p.id == 'burger_grill_2_pad'), isTrue);
      expect(world.groundPads.any((p) => p.id == 'counter_2_pad'), isTrue);
      expect(world.groundPads.any((p) => p.id == 'table_3_unlock'), isTrue);
      expect(world.groundPads.any((p) => p.id == 'table_4_unlock'), isTrue);
    });

    test('Store 2 rush spawn interval scales aggressively with reputation (2.6s -> 0.9s)', () {
      const config = StoreProgressionConfig.store2;
      expect(config.calculateSpawnInterval(0.0), closeTo(2.6, 0.01));
      expect(config.calculateSpawnInterval(50.0), closeTo(1.75, 0.01));
      expect(config.calculateSpawnInterval(100.0), closeTo(0.9, 0.01));
    });

    test('Store 2 serves Burger, Fries & Pizza combo and VIP tables grant +20 bonus tip', () {
      final world = GameWorld(config: StoreProgressionConfig.store2);
      world.parathaStation.isUnlocked = true;
      world.extraStations[0].isUnlocked = true; // Pizza Oven

      // Unlock only VIP Table 3 so diner chooses it
      final vipTable = world.diningTables[2];
      vipTable.isUnlocked = true;

      // Stock Burger, Fries, and Pizza on counter and put cashier on duty
      world.counter.addFoodItem(ItemType.burger);
      world.counter.depositTimer = 0.0;
      world.counter.addFoodItem(ItemType.fries);
      world.counter.depositTimer = 0.0;
      world.counter.addFoodItem(ItemType.pizza);
      world.hireCashier(free: true);
      world.counter.isCashierPresent = true;
      world.counter.serviceTimer = 0.0;

      // Spawn customer ordering 1 Burger + 1 Fries + 1 Pizza at front of queue
      final customer = world.customerSystem.spawnCustomer(
        desiredChai: 1,
        desiredParatha: 1,
        desiredTertiary: 1,
      )!;
      customer.position.x = world.customerSystem.queue.getSlotPosition(0).x;
      customer.position.y = world.customerSystem.queue.getSlotPosition(0).y;
      customer.state = CustomerState.waitingInQueue;

      for (int i = 0; i < 40; i++) {
        world.tick(0.1);
      }
      expect(customer.receivedChai, 1); // Burger
      expect(customer.receivedParatha, 1); // Fries
      expect(customer.receivedTertiary, 1); // Pizza
      expect(customer.isOrderComplete, isTrue);
      expect(customer.assignedTable, vipTable);

      // Move customer to seat and finish eating
      customer.position.x = customer.assignedSeat!.position.x;
      customer.position.y = customer.assignedSeat!.position.y;
      world.tick(0.05);
      expect(customer.state, CustomerState.eating);

      world.tick(10.0);
      expect(vipTable.cashTip, GameBalance.dineInTipMixed + 20.0);
    });

    test('Unlocking Counter #2 enables dual-queue customer routing', () {
      final world = GameWorld(config: StoreProgressionConfig.store2);
      world.counter2!.isUnlocked = true;
      world.hireCashier(free: true);

      // Fill Counter 1 queue with 2 customers
      world.customerSystem.spawnCustomer(desiredChai: 1, desiredParatha: 0);
      world.customerSystem.spawnCustomer(desiredChai: 1, desiredParatha: 0);
      expect(world.customerSystem.queue.count, 2);

      // Next auto-spawned customer should route to Counter 2's shorter queue!
      world.customerSystem.spawnTimer = 10.0;
      world.tick(0.1);
      expect(world.customerSystem.queue2!.count, greaterThanOrEqualTo(1));
    });
  });

  group('M14: Multi-Store Switching & Fresh Economy Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AdsService.instance.testMockReward = true;
    });

    tearDown(() {
      AdsService.instance.testMockReward = false;
    });

    test('Switching from Store 1 to Store 2 preserves independent wallets & gems', () async {
      final controller = GameController(
        world: GameWorld(
          config: StoreProgressionConfig.store1,
          initialRupees: 950,
          initialGems: 14,
        ),
      );
      await controller.saveGame();

      // Switch to Store 2 -> starts completely fresh!
      await controller.switchStore('store_2');
      expect(controller.world.progressionConfig.storeId, 'store_2');
      expect(controller.rupees, 0.0);
      expect(controller.gems, 0);

      // Earn in Store 2
      controller.world.rupees = 300.0;
      controller.world.gems = 4;
      await controller.switchStore('store_1');

      // Store 1 keeps its 950 rupees and 14 gems
      expect(controller.world.progressionConfig.storeId, 'store_1');
      expect(controller.rupees, 950.0);
      expect(controller.gems, 14);

      // Switch back to Store 2 -> restores 300 rupees and 4 gems
      await controller.switchStore('store_2');
      expect(controller.rupees, 300.0);
      expect(controller.gems, 4);
    });

    testWidgets('Locked Store 2 can be unlocked early via Ad on CityMapScreen', (tester) async {
      final controller = GameController(
        world: GameWorld(config: StoreProgressionConfig.store1),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<GameController>.value(
          value: controller,
          child: const MaterialApp(
            home: CityMapScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1/10 OPEN'), findsOneWidget);

      // Tap Shop 2 (Desi Fast Food Corner)
      await tester.tap(find.text('Desi Fast Food Corner'));
      await tester.pumpAndSettle();

      expect(find.text('🎬 UNLOCK EARLY (WATCH AD)'), findsOneWidget);

      // Tap unlock early
      await tester.tap(find.text('🎬 UNLOCK EARLY (WATCH AD)'));
      await tester.pumpAndSettle();

      expect(controller.isStoreUnlocked('store_2'), isTrue);
      expect(find.text('2/10 OPEN'), findsOneWidget);
    });
  });
}
