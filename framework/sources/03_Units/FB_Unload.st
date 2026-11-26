(* 模块说明：收尾支线 B：机械手两次夹取移料（2026-11-20 按现场机械设计重写，2026-11-26 按两片叠置结构修正）。
   设备：D7 平移（真实轴 jixieshou，0..1000mm）、G7 下片升降（0=下降，1=上升）、G8 上片夹爪（1=升起打开，0=压下夹紧）。
   两片铝片各由一个气缸带动，可以各自升降；四种组合的物理含义：
     G7=0 G8=0  两传感器都亮   夹紧，整体缩在平台下方（空闲姿态，空爪横移用这个组合）
     G7=1 G8=1  两传感器都灭   抬到平台上方并打开（下片高于平台，此姿态不能夹料）
     G7=0 G8=1  只有 G7 亮     打开在平台中间（横移到位后从这里开始夹取）
     G7=1 G8=0  两传感器都灭   顶在平台上方夹紧（带料横移走这个姿态）
   22 步顺序（括号内是 18 步原始编号）：
     10 G2 下降   20 G4 提升
     30 (1) G8 打开       40 (2) D7 -> 夹取位1
     50 (3) G7 上升       60 (4) G8 压下夹住
     70 (5) D7 -> 放置位1
     80 (6) G8 打开（料落到平台）      90 (7) D7 -> 放置位1-偏移（往左避让）
    100 (8) G7 下降                   110 (9) G8 压下（两片都缩回）
    120 (10) D7 -> 夹取位2+偏移（以两片都缩回的组合走到待位点）
    130 (11) G8 打开     140 (12) D7 -> 夹取位2（打开着移动进入）
    150 (13) G7 上升     160 (14) G8 压下夹住
    170 (15) D7 -> 放置位2
    180 (16) G8 打开（料落到平台）    190 (17) D7 -> 放置位2+偏移（往右避让）
    200 (18) G7 下降                  210 (19) G8 压下（两片都缩回）
    220 (20) D7 -> 回位
    1000 完成
   夹取动作固定为「上片打开 -> 移动到料边 -> 下片上升 -> 上片压下夹住 -> 带料移动」。
   放料动作固定为「到位 -> 上片打开（料落到平台）-> 横移避让 -> 下片下降 -> 上片压下」。
   关键：打开上片后料已经落在平台上，此时两片都还在料的正上方，
   必须先把 D7 让开再下降，否则下片会在料顶蹭过去。两处避让方向相反：
   放置位1 在左段，往左让（放置位1 - 偏移）；放置位2 在右端，往右让（放置位2 + 偏移）。
   第二段取料前多一步 120：以「两片都缩回」的组合先走到夹取位2+偏移的待位点，
   再打开上片、移动进入，这样横移时整机比料顶面低。
   两地段落的动作要一起改，别只改一半。
   G8 压下时缩回到位传感器不可用（带走料时被下片顶住，恒为 0），判定见 FB_RealCylinder 的 xRetractByTime。
   D7 是真实轴，未回零就收到 Position 会报 2002；本支线只在初始化完成后的自动流程里执行。
   错误码约定：非法步骤码 4400，动作超时码 = 4400 + uiStep。 *)
FUNCTION_BLOCK FB_Unload
VAR_INPUT
    xExecute : BOOL; (* 子流程执行许可；须保持到完成，清 FALSE 复位该流程步骤和错误。 *)
    stRecipe : ST_Recipe; (* 待校验配方或上层传入的运行配方，字段含义见 ST_Recipe。 *)
END_VAR
VAR_IN_OUT
    aCommand : ARRAY[1..24] OF ST_DeviceCommand; (* 统一设备请求数组 1..24；子流程写请求，设备管理器执行。 *)
    aStatus : ARRAY[1..24] OF ST_DeviceStatus; (* 各设备的反馈数组 1..24，供判断忙、完成序号、故障和位置。 *)
    udiCounter : UDINT; (* 全机共享的动作序号计数器，通过引用传递；由 F_NextID 分配，0 不使用。 *)
END_VAR
VAR_OUTPUT
    xDone : BOOL; (* 本子流程完成标志；执行许可撤销后复位。 *)
    xError : BOOL; (* 本设备或本子流程发生故障；具体原因见对应错误码。 *)
    udiErrorID : UDINT; (* 非法步骤码 4400；动作超时码=4400+uiStep，可据此定位本支线等待点。 *)
    uiStep : UINT; (* 当前子步骤：0 待机，10..220 执行动作，1000 完成；切勿在线强制跳步。 *)
END_VAR
VAR
    uiPrevStep : UINT := 65535; (* 上扫描步骤，用于判断本扫描是否刚进入新步骤。 *)
    udiToken : UDINT; (* 本步骤专用动作序号；同一步中的设备共用该号，以排除旧完成信号。 *)
    xEntry : BOOL; (* 本扫描为新步骤入口；用于分配新序号并复位步骤超时计时。 *)
    tonStep : TON; (* 步骤超时定时器；进入新步骤时复位，超时错误码由模块及当前步号组成。 *)
END_VAR
FUNCTION_BLOCK FB_Unload
(* 执行许可撤销即复位；步骤入口换新序号，每步等待本次动作完成，超时码=模块基码+步号。 *)
IF NOT xExecute THEN uiStep := 0; xError := FALSE; udiErrorID := 0; END_IF;
xEntry := uiStep <> uiPrevStep;
IF xEntry THEN udiToken := F_NextID(udiCounter); END_IF;
uiPrevStep := uiStep;
tonStep(IN := xExecute AND (uiStep > 0) AND (uiStep < 1000) AND NOT xEntry, PT := stRecipe.tStepTimeout);
IF xExecute AND NOT xError THEN
CASE uiStep OF
0: (* 待机；许可有效时进入首个动作。 *) uiStep := 10;
10: (* B010 侧挡 G2 三缸下降放行，给机械手让开落料通道。 *)
aCommand[10] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[10], udiToken) THEN uiStep := 20; END_IF;
20: (* B020 流利条 G4 提升，同上。 *)
aCommand[12] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[12], udiToken) THEN uiStep := 30; END_IF;
30: (* B030 (1) G8 夹爪打开：1 = 打开，0 = 夹紧（现场定义）。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 40; END_IF;
40: (* B040 (2) D7 平移到夹取位 1。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrGripPick1, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 50; END_IF;
50: (* B050 (3) G7 升到高位：到夹取位之后再抬，避免低位横移刮料。 *)
aCommand[15] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[15], udiToken) THEN uiStep := 60; END_IF;
60: (* B060 (4) G8 夹取第一件：0 = 夹紧。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 70; END_IF;
70: (* B070 (5) 带料 D7 平移到放置位 1；高位带料横移由互锁保证。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrGripDrop1, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 80; END_IF;
80: (* B080 (6) G8 上片打开，第一件料落到平台放置位 1。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 90; END_IF;
90: (* B090 (7) D7 先往左避让一个接近偏移（放置位1 - 偏移），让开刚放下的料。
         避让必须在下降之前：两片还在料的上方，原地下降会蹭到料顶。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken,
    stRecipe.lrGripDrop1 - stRecipe.lrGripApproach, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 100; END_IF;
100: (* B100 (8) G7 下片下降，让到平台下方。此时已让开料，下降不碰料。 *)
aCommand[15] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[15], udiToken) THEN uiStep := 110; END_IF;
110: (* B110 (9) G8 上片压下，两片贴合缩回平台下方（空闲姿态），可以安全横移。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 120; END_IF;
120: (* B120 (10) D7 以「两片都缩回」的组合移动到夹取位2 + 接近偏移，也就是第二次夹取的待位点。
         先下去再横移：这个姿态整机缩在平台下方，从第一件料旁边经过不会刮到料顶。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken,
    stRecipe.lrGripPick2 + stRecipe.lrGripApproach, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 130; END_IF;
130: (* B130 (11) G8 上片打开，准备从平台中间进入夹取第二件。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 140; END_IF;
140: (* B140 (12) D7 移动进入夹取位 2。上片打开着进来，下片还在平台下方。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrGripPick2, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 150; END_IF;
150: (* B150 (13) G7 下片上升，把第二件托到平台上方。 *)
aCommand[15] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[15], udiToken) THEN uiStep := 160; END_IF;
160: (* B160 (14) G8 上片压下夹住第二件。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 170; END_IF;
170: (* B170 (15) 带料 D7 平移到放置位 2。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrGripDrop2, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 180; END_IF;
180: (* B180 (16) G8 上片打开，第二件料落到平台放置位 2。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 190; END_IF;
190: (* B190 (17) D7 先往右避让一个接近偏移（放置位2 + 偏移），让开刚放下的第二件。
         与第一件方向相反：这里放置位在右端，往右让才不会扫过料。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken,
    stRecipe.lrGripDrop2 + stRecipe.lrGripApproach, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 200; END_IF;
200: (* B200 (18) G7 下片下降，让到平台下方。 *)
aCommand[15] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[15], udiToken) THEN uiStep := 210; END_IF;
210: (* B210 (19) G8 上片压下，两片贴合回到空闲姿态。 *)
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[16], udiToken) THEN uiStep := 220; END_IF;
220: (* B220 (20) 空爪回位到 lrGripperHome。 *)
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrGripperHome, stRecipe.lrGripVelocity);
IF F_Done(aStatus[7], udiToken) THEN uiStep := 1000; END_IF;
1000: (* 本支线完成，保持至 xExecute 撤销。 *) ;
ELSE xError := TRUE; udiErrorID := 4400;
END_CASE;
IF tonStep.Q THEN xError := TRUE; udiErrorID := 4400 + UINT_TO_UDINT(uiStep); END_IF;
END_IF;
xDone := xExecute AND (uiStep = 1000) AND NOT xError;
