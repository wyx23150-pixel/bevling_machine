(* 模块说明：初始姿态整理流程。10/15/20 步先摆好不影响定长的姿态（含机械手两片归位），25 步 D5 回零落到零位，
   28 步回零其余真实轴，30 步确认零位，35 步按配方绝对定位。初始化全程不抬升定长上下。 *)
FUNCTION_BLOCK FB_Initialize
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
    udiErrorID : UDINT; (* 非法步骤码 4600；动作超时码=4600+uiStep，可据此定位本支线等待点。 *)
    uiStep : UINT; (* 当前子步骤：0 待机，10 抬刀/抬压/打开上片，15 下片下降，20 避让并压下上片，25 回零 D5，28 回零其余轴，30 确认零位，35 定位，1000 完成。 *)
END_VAR
VAR
    uiPrevStep : UINT := 65535; (* 上扫描步骤，用于判断本扫描是否刚进入新步骤。 *)
    udiToken : UDINT; (* 本步骤专用动作序号；同一步中的设备共用该号，以排除旧完成信号。 *)
    xEntry : BOOL; (* 本扫描为新步骤入口；用于分配新序号并复位步骤超时计时。 *)
    tonStep : TON; (* 步骤超时定时器；进入新步骤时复位，超时错误码由模块及当前步号组成。 *)
END_VAR
FUNCTION_BLOCK FB_Initialize
(* 执行许可撤销即复位；步骤入口换新序号，每步等待本次动作完成，超时码=模块基码+步号。 *)
IF NOT xExecute THEN uiStep := 0; xError := FALSE; udiErrorID := 0; END_IF;
xEntry := uiStep <> uiPrevStep;
IF xEntry THEN udiToken := F_NextID(udiCounter); END_IF;
uiPrevStep := uiStep;
tonStep(IN := xExecute AND (uiStep > 0) AND (uiStep < 1000) AND NOT xEntry, PT := stRecipe.tStepTimeout);
IF xExecute AND NOT xError THEN
CASE uiStep OF
0: (* 待机；许可有效时进入首个动作。 *) uiStep := 10;
10: (* 初始化 10：同时抬起 G9 盘刀、抬起 G1 下压、打开 G8 夹爪（上片升起），三项都完成才继续。
        机械手结构（2026-11-26 现场确认）：G7 管下片升降、G8 管上片，两片叠在一起各自升降。
        程序内部 1 = 打开（上片升起），0 = 夹紧（上片压下）。
        先打开上片，下一步下片下降才有空间，互锁也才会放行。 *)
aCommand[17] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[9] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[17], udiToken) AND F_Done(aStatus[9], udiToken) AND F_Done(aStatus[16], udiToken) THEN uiStep := 15; END_IF;
15: (* 初始化 15：G7 下片降到平台下方。上一步已把上片打开，这里是空爪下降。
        必须先降下片，下一步上片才压得到底；两片都到位才是真正的空闲姿态。 *)
aCommand[15] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[15], udiToken) THEN uiStep := 20; END_IF;
20: (* 初始化 20：G2 三缸下降放行、G3 释放、G4 提升、G8 上片压下。
        G8 压到底后两片贴合、整体缩在平台下方，这就是空闲姿态；这个姿态下横移会撞平台，
        所以互锁不允许在「两片都下降」的组合下移动 D7。
        这里刻意不给 D5 发定位命令：真实轴未回零就收 Position 会立刻报 2002，
        D5 的安全姿态要等它自己回零之后（第 25 步）才能建立。 *)
aCommand[10] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[11] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[12] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[10], udiToken) AND F_Done(aStatus[11], udiToken) AND F_Done(aStatus[12], udiToken) AND F_Done(aStatus[16], udiToken) THEN uiStep := 25; END_IF;
25: (* 初始化 25：先只回零 D5 定长上下，回零即落到零位。初始化全程不抬升，
       抬升只发生在自动流程切割前避让机械手那一步（FB_ClearLength 第 30 步）。
       单独一步是为了让 D5 先确定在低位，随后的 D4 回零行程才安全。 *)
aCommand[5] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
IF F_Done(aStatus[5], udiToken) THEN uiStep := 28; END_IF;
28: (* 初始化 28：回零 D2 走刀、D4 定长左右、D7 机械手平移、D8 平台旋转、D9 侧推滑台。
       这几个轴都必须在绝对定位之前回零，否则定位报 2002 且「全部轴已回零」永远为假。
       D9 的回零方式与原点信号来自轴配置（CmpHCMotion.MC_Homing），程序里不额外接传感器。
       D7 同为真实轴，回零方式同样来自轴配置；此时 G7 已在第 15 步降到低位，
       如果 jixieshou 的回零动作会横扫全行程、低位会扫到机构，需要把 G7 抬升挪到回零之前。 *)
aCommand[2] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
aCommand[4] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
aCommand[7] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
aCommand[8] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
aCommand[18] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
IF F_Done(aStatus[2], udiToken) AND F_Done(aStatus[4], udiToken) AND F_Done(aStatus[7], udiToken)
   AND F_Done(aStatus[8], udiToken) AND F_Done(aStatus[18], udiToken) THEN uiStep := 30; END_IF;
30: (* 初始化 30：确认 D5 在零位。回零坐标本来就是 0 时这一步是空走；
       D4 横移前必须在低位，所以这一步不能和下一步合并。 *)
aCommand[5] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrLengthDown, stRecipe.lrLengthLiftVelocity);
IF F_Done(aStatus[5], udiToken) THEN uiStep := 35; END_IF;
35: (* 初始化 35：D2/D4/D7/D8/D9 移至初始坐标；D4 此时可以安全横移。
       D7 回零后直接站到回位 lrGripHome，速度用 lrGripVelocity（D7 行程 1 米，10mm/s 会超时）。
       D9 在回零后直接站到等待位 lrSidePushWait，和 D4 一样「先回零再到岗」；
       它此时能动的提前条件是第 10 步 G1 已抬、第 20 步 G3 已松，互锁自然放行。
       D5 在第 30 步已确认停在零位，本步不动它，完成即结束：再来一次 F_At 只会重复确认已知状态。 *)
aCommand[2] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrCutHome, stRecipe.lrPositionVelocity);
aCommand[4] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrLengthPosition, stRecipe.lrLengthVelocity);
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrGripperHome, stRecipe.lrGripVelocity);
aCommand[8] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[18] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrSidePushWait, stRecipe.lrSidePushVelocity);
IF F_Done(aStatus[2], udiToken) AND F_Done(aStatus[4], udiToken) AND F_Done(aStatus[7], udiToken)
   AND F_Done(aStatus[8], udiToken) AND F_Done(aStatus[18], udiToken) THEN uiStep := 1000; END_IF;
1000: (* 本支线完成，保持至 xExecute 撤销。 *) ;
ELSE xError := TRUE; udiErrorID := 4600;
END_CASE;
IF tonStep.Q THEN xError := TRUE; udiErrorID := 4600 + UINT_TO_UDINT(uiStep); END_IF;
END_IF;
xDone := xExecute AND (uiStep = 1000) AND NOT xError;
