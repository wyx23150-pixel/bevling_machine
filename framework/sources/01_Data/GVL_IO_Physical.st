(* 模块说明：物理 I/O 符号层——传感器与电磁阀的唯一入口。
   本 GVL 刻意不带 AT %I* / AT %Q* 地址：通道由 InoProShop 的 I/O 映射页手工绑定，
   因此增减模块、调整 Local Bus 顺序都不会让符号与通道错位（地址由编译器重排，符号绑定不变）。

   极性约定（软件语义固定，与接线方式解耦）：
     DO  TRUE = 阀得电 = 设备动作（下压 / 伸出 / 下降）
     DI  TRUE = 该端到位
   若现场接线极性相反，只在本层取反，不改上层任何流程或互锁代码。

   当前分配建议（硬件工程师可调整，调整后同步改本注释即可）：
     DO  GL20_0032ETN  QB(I) bit0..bit4  -> G1左 / G1右 / G2-300 / G2-450 / G2-600
     DO  GL20_0032ETN  QB(I) bit5..bit6  -> G3 / G9
     DO  GL20_0032ETN  剩余位             -> G7 机械手升降 / G8 机械手夹爪 / G4 流利条升降
     DO  指示灯另分配                    -> 绿灯 / 红灯
     DI  GL20_3200END  DI00..DI09        -> G1左(2) G2-300(2) G3(1) G9(2) G1右(2)
     DI  GL20_3200END  DI10..DI13        -> G2-450(2) G2-600(2)
     DI  必须另加模块                    -> G7/G8 回位(2) + 面板 8 点（G4 两路暂不接）

   注意：G2 从单缸改成 300/450/600 三缸后，输出多占 2 点、输入多占 4 点。
   侧推 G3 与机械手 G7/G8 都是单边传感器（只装回位端），比双端方案少 4 点；
   G4 流利条的两端传感器当前故障、程序暂不读取，所以 DI 实际只需 15 点，3200END 的 16 点仍差面板 8 点。
   旧符号 xDoG2Valve / xDiG2Retract / xDiG2Extend 已停用，保留仅为避免已画好的
   映射页断开时报“符号不存在”，物理通道改绑到下方三个新阀与六个新限位符号。
*)
VAR_GLOBAL
    (* ===== 数字输出：GL20-0032ETN，单电控阀，高电平使能 ===== *)
    xDoG1ValveL : BOOL; (* G1 左压板阀：TRUE=下压，FALSE=抬起。建议 QB(I) bit0。 *)
    xDoG1ValveR : BOOL; (* G1 右压板阀：与左阀同命令同步动作。建议 QB(I) bit1。 *)
    (* 极性（2026-11-25 现场确认）：三个侧挡阀**得电 = 该缸上升 = 挡料**，失电 = 下降放行。
       TRUE/FALSE 描述的是阀电平；机械方向与「Retract/Extend」两个名字无关，按下面的注释为准。 *)
    xDoG2Valve300 : BOOL; (* G2 料型 300 侧挡阀：TRUE=该缸上升挡料，FALSE=下降放行。建议 QB(I) bit2。 *)
    xDoG2Valve450 : BOOL; (* G2 料型 450 侧挡阀：TRUE=该缸上升挡料，FALSE=下降放行。建议 QB(I) bit3。 *)
    xDoG2Valve600 : BOOL; (* G2 料型 600 侧挡阀：TRUE=该缸上升挡料，FALSE=下降放行。建议 QB(I) bit4。 *)
    xDoG3Valve : BOOL; (* G3 侧推阀：TRUE=侧推推出，FALSE=收回。建议 QB(I) bit5。
        注意：现场（2026-11-27 改动）该阀已改成 1=推出、0=收回，与「TRUE=推出」一致，
        所以 FB_RealCylinder.xInvertValve 已改回 FALSE，不要在映射页或接线里再翻一次。 *)
    xDoG9Valve : BOOL; (* G9 盘刀升降阀：TRUE=下降进刀，FALSE=提升。建议 QB(I) bit6。 *)
    xDoG7Valve : BOOL; (* G7 机械手升降阀：TRUE=上升，FALSE=下降（下降为失电回位端）。待分配剩余 DO 位。 *)
    xDoG8Valve : BOOL; (* G8 机械手夹爪阀：TRUE=打开，FALSE=夹紧（夹紧为失电回位端）。待分配剩余 DO 位。 *)
    xDoG4Valve : BOOL; (* G4 流利条升降阀：TRUE=提升，FALSE=下降。待分配剩余 DO 位。 *)

    (* ===== 已停用：G2 原单缸阀。物理接线改绑 xDoG2Valve300/450/600，本符号保留不复用。 ===== *)
    xDoG2Valve : BOOL; (* 停用：G2 单缸阀旧符号，程序不再写入，保留仅为兼容已有映射页。 *)

    (* ===== 面板指示灯：两个纯输出，只有电平没有反馈 ===== *)
    xDoLampGreen : BOOL; (* 绿灯：手动/就绪常亮，自动循环运行中慢闪。 *)
    xDoLampRed : BOOL; (* 红灯：停机或故障时常亮。 *)

    (* ===== 数字输入：GL20-3200END，G1 双压板 4 点 + G3/G9 各 2 点 + G2 三缸 6 点 ===== *)
    (* G1 下压左压板 *)
    xDiG1LRetract : BOOL; (* 左缸抬起到位。建议 DI00。 *)
    xDiG1LExtend : BOOL; (* 左缸下压到位。建议 DI01。 *)

    (* 名字里的 Retract / Extend 指「失电端 / 得电端」，不是机械方向。
       G2 侧挡：得电端 = 上升挡料，失电端 = 下降放行。 *)
    (* G2 侧挡 300 缸 *)
    xDiG2_300Retract : BOOL; (* 300 缸下降到位（失电端/放行位）。建议 DI02。 *)
    xDiG2_300Extend : BOOL; (* 300 缸上升到位（得电端/挡料位）。建议 DI03。 *)

    (* G3 侧推气缸：单边传感器，现场只装「收回到位」一个点。
       程序用 FB_RealCylinder 的退让模式反推伸出（缩回信号消失并稳定 1s 即认为已探出），
       所以只接下面这一个符号；xDiG3Extend 保留但不再接线（置 FALSE 常量）。 *)
    xDiG3Retract : BOOL; (* G3 收回到位。建议 DI04。 *)
    xDiG3Extend : BOOL; (* 停用：G3 无探出到位传感器，程序不再读该点。 *)

    (* G9 盘刀升降 *)
    xDiG9Retract : BOOL; (* G9 提升到位。建议 DI06。 *)
    xDiG9Extend : BOOL; (* G9 下降到位。建议 DI07。 *)

    (* G1 下压右压板：与左压板同属设备索引 9，两组传感器必须同时到位才算该端到位 *)
    xDiG1RRetract : BOOL; (* 右缸抬起到位。建议 DI08。 *)
    xDiG1RExtend : BOOL; (* 右缸下压到位。建议 DI09。 *)

    (* G2 侧挡 450 / 600 缸：新增 4 点，3200END 已无空位，需另加 DI 模块或换 32 点模块 *)
    xDiG2_450Retract : BOOL; (* 450 缸下降到位（失电端/放行位）。 *)
    xDiG2_450Extend : BOOL; (* 450 缸上升到位（得电端/挡料位）。 *)
    xDiG2_600Retract : BOOL; (* 600 缸下降到位（失电端/放行位）。 *)
    xDiG2_600Extend : BOOL; (* 600 缸上升到位（得电端/挡料位）。 *)

    (* ===== 机械手两个气缸：上下两片铝片各自由一个气缸带动，只装失电回位端传感器。
       上片「升起」没有传感器，靠 FB_RealCylinder.xExtendByRetract 反推； ===== *)
    xDiG7Retract : BOOL; (* G7 机械手下片「下降到位」。待分配 DI 位。 *)
    xDiG8Retract : BOOL; (* G8 机械手上片「压下到底」（两片贴合）。待分配 DI 位。
        下片升起时会顶住上片，带料夹紧时本信号恒为 0，只有空载贴合才亮；
        程序不用它判「夹紧完成」，改由 xRetractByTime 按时间认定。 *)

    (* ===== 流利条升降 G4：两端传感器 2026-11-25 起暂时停用（现场报故障）。
       程序改为盲走：命令后 2 秒认定到位，不读这两个点（FB_DeviceManager 里 xIgnoreSensors := TRUE）。
       符号保留，传感器修好后把形参换回这两个符号、xIgnoreSensors 改 FALSE 即恢复。 ===== *)
    xDiG4Retract : BOOL; (* 停用：G4 流利条「下降到位」，程序暂不读取。 *)
    xDiG4Extend : BOOL; (* 停用：G4 流利条「提升到位」，程序暂不读取。 *)

    (* ===== 已停用：G2 原单缸限位。改用上方三缸各自的六个限位符号。 ===== *)
    xDiG2Retract : BOOL; (* 停用：G2 单缸下降到位旧符号，程序不再读取。 *)
    xDiG2Extend : BOOL; (* 停用：G2 单缸上升到位旧符号，程序不再读取。 *)

    (* ===== 定长光电：D6，遮挡=有料。通道由映射页手工绑定，接哪个模块哪一位都行 ===== *)
    xDiMaterialLength : BOOL; (* 定长光电：TRUE=被遮挡=料已到位。建议接在还空着的 DI 上。 *)

    (* ===== 预留：喷油 / 吹气（本轮不接，占位避免后期改结构） ===== *)
    xDoG5Spray : BOOL; (* 喷油阀：TRUE=喷油。待分配。 *)
    xDoG6Air : BOOL; (* 吹气阀：TRUE=吹气。待分配。 *)

    (* ===== 测试控制面板输入：符号名固定，通道同样由映射页手工绑定 ===== *)
    (* 极性：除急停与停止外，均为常开触点，按下/到位为 TRUE。 *)
    xDiPanelAutoMode : BOOL; (* 自动/手动旋钮：TRUE=自动，FALSE=手动。 *)
    xDiPanelSafetyPermit : BOOL; (* 安全许可旋钮：TRUE=许可。 *)
    xDiEStop : BOOL; (* 急停自锁按钮，常开，按下=TRUE=不安全；断线读 FALSE 软件无法分辨，需外部安全回路。 *)
    xDiPanelRunStart : BOOL; (* 启动按钮，常开，按下=TRUE；上升沿把整机置为运行态。 *)
    xDiPanelRunStop : BOOL; (* 停止按钮，常闭：未按=TRUE，按下=FALSE；逻辑层取反后按上升沿处理。 *)
    xDiPanelStart : BOOL; (* start 按钮，常开，按下=TRUE；自动循环启动，须已初始化到 Ready。 *)
    xDiPanelInit : BOOL; (* 初始化按钮，常开，按下=TRUE。 *)
    xDiPanelReset : BOOL; (* 报警复位按钮，常开，按下=TRUE。 *)
END_VAR
