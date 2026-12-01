import 'package:material_ui/material_ui.dart';

import '../../engine/customer_ai.dart';
import '../../engine/entities.dart';
import '../../engine/game_world.dart';
import '../../engine/staff_ai.dart';
import '../../engine/vip_car.dart';
import 'sprite_renderer.dart';

/// 60 FPS CustomPainter rendering the Dhaba world, stations, entities, cash bundles, and popups.
class WorldPainter extends CustomPainter {
  final GameWorld world;
  final Offset cameraOffset;

  WorldPainter({required this.world, required this.cameraOffset});

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Transform world coordinates relative to camera center
    canvas.save();
    canvas.translate(
      size.width / 2 - cameraOffset.dx,
      size.height / 2 - cameraOffset.dy,
    );

    // 1.5 Draw Grand Trunk Highway Exterior Environment (Road, sidewalk, curbs, truck, rickshaw, signboard)
    SpriteRenderer.drawExteriorEnvironment(
      canvas,
      world.worldWidth,
      world.worldHeight,
      world.wallThickness,
    );

    // 1.6 Draw VVIP Luxury Car on GT Highway (M10)
    if (world.activeVipCar != null &&
        world.activeVipCar!.state != CarState.despawned) {
      SpriteRenderer.drawVipCar(canvas, world.activeVipCar!);
    }

    // 2. Draw Floor (Store 1 classic tiles OR Store 2 Multi-Room layout)
    SpriteRenderer.drawFloor(
      canvas,
      world.worldWidth,
      world.worldHeight,
      world.wallThickness,
      isStore2: world.isStore2,
    );

    // 3. Draw In-Place Machine Upgrade & Floor Unlock Pads (M4)
    for (final pad in world.groundPads) {
      SpriteRenderer.drawGroundPad(canvas, pad);
    }

    // 3.5 Draw Ground Deal Pad (M9)
    if (world.isDealPadActive && world.availableDeal != null) {
      SpriteRenderer.drawDealPad(
        canvas,
        world.dealPadPosition,
        world.dealPadWidth,
        world.dealPadHeight,
        world.availableDeal!,
      );
    }

    // 4. Draw Unlocked Dining Tables (M4 & M14 VIP Tables)
    for (final table in world.diningTables) {
      SpriteRenderer.drawDiningTable(canvas, table, isStore2: world.isStore2);
    }

    // 5. Draw Boundary Walls
    SpriteRenderer.drawWalls(
      canvas,
      world.worldWidth,
      world.worldHeight,
      world.wallThickness,
    );

    // 5.5 Draw Automatic Sliding Double Doors (with motion sensor & glass panels)
    SpriteRenderer.drawAutomaticDoors(
      canvas,
      world.worldWidth,
      world.worldHeight,
      world.wallThickness,
      world.doorOpenFactor,
    );

    // 6. Draw Stations (Primary, Secondary, Extra Fast Food Stations, Counters, Trash Bin)
    SpriteRenderer.drawChaiStation(canvas, world.chaiStation);
    SpriteRenderer.drawParathaStation(canvas, world.parathaStation);
    for (final s in world.extraStations) {
      SpriteRenderer.drawParathaStation(canvas, s);
    }
    SpriteRenderer.drawServingCounter(canvas, world.counter);
    if (world.counter2 != null && world.counter2!.isUnlocked) {
      SpriteRenderer.drawServingCounter(canvas, world.counter2!);
    }
    SpriteRenderer.drawTrashBin(canvas, world.trashBin);

    // 7. Draw Ground Cash Bundles
    for (final bundle in world.cashBundles) {
      SpriteRenderer.drawCashBundle(canvas, bundle);
    }

    // 8. Draw Characters (Player, Customers, and Staff) sorted by Y-depth
    final characters = <dynamic>[
      world.player,
      ...world.customerSystem.activeCustomers,
      ...world.staff,
    ]..sort((a, b) => a.position.y.compareTo(b.position.y));

    for (final char in characters) {
      if (char is PlayerEntity) {
        SpriteRenderer.drawPlayer(canvas, char);
      } else if (char is CustomerEntity) {
        SpriteRenderer.drawCustomer(canvas, char, isStore2: world.isStore2);
      } else if (char is StaffEntity) {
        if (char.role == StaffRole.cashier) {
          SpriteRenderer.drawCashier(canvas, char);
        } else {
          SpriteRenderer.drawHelper(canvas, char);
        }
      }
    }

    // 9. Draw Floating "+Rs X" popups
    SpriteRenderer.drawFloatingTexts(canvas, world.floatingTexts);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant WorldPainter oldDelegate) {
    return true; // Driven by the 60 FPS Ticker loop
  }
}
