import 'package:flutter/material.dart';

import 'controllers/ble_home_controller.dart';
import 'services/map_config_repository.dart';
import 'services/schedule_repository.dart';
import 'theme/app_colors.dart';
import 'widgets/ble_tabs.dart';
import 'widgets/icon_tab_navigation.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await MapConfigRepository.init();
  final scheduleRepository = await ScheduleRepository.open();
  runApp(MirsBleApp(scheduleRepository: scheduleRepository));
}

class MirsBleApp extends StatelessWidget {
  const MirsBleApp({super.key, this.scheduleRepository});

  final ScheduleRepository? scheduleRepository;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'マツナビ',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.action,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: ThemeMode.dark,
      home: BleHomePage(scheduleRepository: scheduleRepository),
    );
  }
}

class BleHomePage extends StatefulWidget {
  const BleHomePage({super.key, this.scheduleRepository});

  final ScheduleRepository? scheduleRepository;

  @override
  State<BleHomePage> createState() => _BleHomePageState();
}

class _BleHomePageState extends State<BleHomePage> {
  late final BleHomeController _controller;

  @override
  void initState() {
    super.initState();
    _controller = BleHomeController(
      scheduleRepository: widget.scheduleRepository,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Scaffold(
          body: IndexedStack(
            index: _controller.selectedTabIndex,
            children: [
              MapSwitchTab(
                status: _controller.status,
                statusAnnouncement: _controller.statusAnnouncement,
                notice: _controller.activeNotice,
                onStatusPressed: _controller.showStatusAnnouncement,
                activeMap: _controller.activeMapConfig,
                maps: _controller.allMaps,
                onMapSelected: _controller.switchMap,
                onMapAdded: _controller.addMap,
                onMapDeleted: _controller.deleteMap,
                onDone: () => _controller.selectTab(1),
                mapReceiveHost: _controller.mapReceiveHost,
              ),
              BleHomeTab(
                mapSelection: _controller.mapSelection,
                status: _controller.status,
                statusAnnouncement: _controller.statusAnnouncement,
                notice: _controller.activeNotice,
                permissionsPermanentlyDenied:
                    _controller.permissionsPermanentlyDenied,
                onMapChanged: _controller.setSelectedMapPoints,
                onSelectionIdleChanged: _controller.setSelectionIdle,
                onVertexCountChanged: _controller.setVertexCount,
                onShapeTemplateSelected: _controller.applyShapeTemplate,
                onRotateSelection: _controller.rotateSelection,
                onLog: _controller.addLog,
                onPermissionSettings: _controller.openPermissionSettings,
                onClearSelection: _controller.clearSelection,
                onSend: _controller.sendPressed,
                onStatusPressed: _controller.showStatusAnnouncement,
                sendCompleted: _controller.sendCompleted,
                sendButtonState: _controller.sendButtonState,
                canSend: _controller.canSendSelectedMap,
                activeMap: _controller.activeMapConfig,
              ),
              ScheduleTab(
                status: _controller.status,
                statusAnnouncement: _controller.statusAnnouncement,
                notice: _controller.activeNotice,
                onStatusPressed: _controller.showStatusAnnouncement,
                host: _controller.scheduleDialogHost,
              ),
              BleLogsTab(
                logs: _controller.logs,
                status: _controller.status,
                statusAnnouncement: _controller.statusAnnouncement,
                notice: _controller.activeNotice,
                onStatusPressed: _controller.showStatusAnnouncement,
              ),
            ],
          ),
          bottomNavigationBar: IconTabNavigation(
            currentIndex: _controller.selectedTabIndex,
            onTap: _controller.selectTab,
          ),
        );
      },
    );
  }
}
