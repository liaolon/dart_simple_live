import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_core/simple_live_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('resumes danmaku after returning from the background', () {
    final controller = LiveRoomController(
      pSite: Site(
        id: 'test',
        name: 'Test',
        logo: '',
        liveSite: LiveSite(),
      ),
      pRoomId: '1',
    );
    var pauseCount = 0;
    var clearCount = 0;
    var resumeCount = 0;

    controller.initDanmakuController(
      DanmakuController<dynamic>(
        addDanmaku: (_) {},
        updateOption: (_) {},
        pause: () => pauseCount++,
        resume: () => resumeCount++,
        clear: () => clearCount++,
        getOption: () => const DanmakuOption(),
        isRunning: () => true,
        findDanmaku: (_) => <DanmakuItem<dynamic>>[],
        findSingleDanmaku: (_) => null,
        getViewWidth: () => 0,
        getViewHeight: () => 0,
        scrollDanmaku: <DanmakuItem<dynamic>>[],
        staticDanmaku: <DanmakuItem<dynamic>>[],
        specialDanmaku: <DanmakuItem<dynamic>>[],
      ),
    );

    controller.didChangeAppLifecycleState(AppLifecycleState.paused);

    expect(controller.isBackground, isTrue);
    expect(pauseCount, 1);
    expect(clearCount, 1);

    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);

    expect(controller.isBackground, isFalse);
    expect(resumeCount, 1);
  });
}
