(* 模块说明：初始姿态整理流程。20 步先摆好不影响定长的姿态，25 步 D5 回零落到零位，
   28 步回零其余真实轴，30 步确认零位，35 步按配方绝对定位。初始化全程不抬升定长上下。 *)
FUNCTION_BLOCK FB_Initialize
VAR_INPUT
    xExecute : BOOL; (* 子流程执行许可；须保持到完成，清 FALSE 复位该流程步骤和错误。 *)
    stRecipe : ST_Recipe; (* 待校验配方或上层传入的运行配方，字段含义见 ST_Recipe。 *)
END_VAR
VAR_IN_OUT
    aCommand : ARRAY[1..17] OF ST_DeviceCommand; (* 统一设备请求数组 1..17；子流程写请求，设备管理器执行。 *)
    aStatus : ARRAY[1..17] OF ST_DeviceStatus; (* 各设备的反馈数组 1..17，供判断忙、完成序号、故障和位置。 *)
    udiCounter : UDINT; (* 全机共享的动作序号计数器，通过引用传递；由 F_NextID 分配，0 不使用。 *)
END_VAR
VAR_OUTPUT
    xDone : BOOL; (* 本子流程完成标志；执行许可撤销后复位。 *)
    xError : BOOL; (* 本设备或本子流程发生故障；具体原因见对应错误码。 *)
    udiErrorID : UDINT; (* 非法步骤码 4600；动作超时码=4600+uiStep，可据此定位本支线等待点。 *)
    uiStep : UINT; (* 当前子步骤：0 待机，10/20 摆姿态，25 回零 D5，28 回零其余轴，30 确认零位，35 定位，40 确认，1000 完成。 *)
END_VAR
VAR
    uiPrevStep : UINT := 65535; (* 上扫描步骤，用于判断本扫描是否刚进入新步骤。 *)
    udiToken : UDINT; (* 本步骤专用动作序号；同一步中的设备共用该号，以排除旧完成信号。 *)
    xEntry : BOOL; (* 本扫描为新步骤入口；用于分配新序号并复位步骤超时计时。 *)
    tonStep : TON; (* 步骤超时定时器；进入新步骤时复位，超时错误码由模块及当前步号组成。 *)
    tonSpray : TON; (* 通用子流程模板的喷油定时器，只有 FB_ReturnKnife 用其完成条件。 *)
END_VAR
FUNCTION_BLOCK FB_Initialize
(* 执行许可撤销即复位；步骤入口换新序号，每步等待本次动作完成，超时码=模块基码+步号。 *)
IF NOT xExecute THEN uiStep := 0; xError := FALSE; udiErrorID := 0; END_IF;
xEntry := uiStep <> uiPrevStep;
IF xEntry THEN udiToken := F_NextID(udiCounter); END_IF;
uiPrevStep := uiStep;
tonStep(IN := xExecute AND (uiStep > 0) AND (uiStep < 1000) AND NOT xEntry, PT := stRecipe.tStepTimeout);
tonSpray(IN := xExecute AND (uiStep = 10) AND aStatus[13].xActive, PT := stRecipe.tSpray);
IF xExecute AND NOT xError THEN
CASE uiStep OF
0: (* 待机；许可有效时进入首个动作。 *) uiStep := 10;
10: (* 仿真初始化 10：同时抬起 G9、抬起 G1、打开 G8，三项都完成才继续。 *)
aCommand[17] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[9] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[16] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[17], udiToken) AND F_Done(aStatus[9], udiToken) AND F_Done(aStatus[16], udiToken) THEN uiStep := 20; END_IF;
20: (* 初始化 20：G2 提升、G3 释放、G4 提升、G7 下降。
       这里刻意不给 D5 发定位命令：真实轴未回零就收 Position 会立刻报 2002，
       D5 的安全姿态要等它自己回零之后（第 26 步）才能建立。 *)
aCommand[10] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[11] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
aCommand[12] := F_Command(E_DeviceAction.Position, udiToken, 1.0, stRecipe.lrPositionVelocity);
aCommand[15] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[10], udiToken) AND F_Done(aStatus[11], udiToken) AND F_Done(aStatus[12], udiToken) AND F_Done(aStatus[15], udiToken) THEN uiStep := 25; END_IF;
25: (* 初始化 25：先只回零 D5 定长上下，回零即落到零位。初始化全程不抬升，
       抬升只发生在自动流程切割前避让机械手那一步（FB_ClearLength 第 30 步）。
       单独一步是为了让 D5 先确定在低位，随后的 D4 回零行程才安全。 *)
aCommand[5] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
IF F_Done(aStatus[5], udiToken) THEN uiStep := 28; END_IF;
28: (* 初始化 28：回零 D2 走刀、D4 定长左右、D8 平台旋转。
       这三个轴都必须在绝对定位之前回零，否则定位报 2002 且「全部轴已回零」永远为假。
       D3 盘刀是连续旋转主轴，自动流程只下发 Run 不定位，因此不参与回零，也不占本步完成条件。 *)
aCommand[2] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
aCommand[4] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
aCommand[8] := F_Command(E_DeviceAction.Home, udiToken, 0.0, 0.0);
IF F_Done(aStatus[2], udiToken) AND F_Done(aStatus[4], udiToken) AND F_Done(aStatus[8], udiToken) THEN uiStep := 30; END_IF;
30: (* 初始化 30：确认 D5 在零位。回零坐标本来就是 0 时这一步是空走；
       D4 横移前必须在低位，所以这一步不能和下一步合并。 *)
aCommand[5] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrLengthDown, stRecipe.lrLengthLiftVelocity);
IF F_Done(aStatus[5], udiToken) THEN uiStep := 35; END_IF;
35: (* 初始化 35：D2/D4/D7/D8 移至初始坐标；D4 此时可以安全横移。 *)
aCommand[2] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrCutHome, stRecipe.lrPositionVelocity);
aCommand[4] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrLengthPosition, stRecipe.lrLengthVelocity);
aCommand[7] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrGripperHome, stRecipe.lrPositionVelocity);
aCommand[8] := F_Command(E_DeviceAction.Position, udiToken, 0.0, stRecipe.lrPositionVelocity);
IF F_Done(aStatus[2], udiToken) AND F_Done(aStatus[4], udiToken) AND F_Done(aStatus[7], udiToken) AND F_Done(aStatus[8], udiToken) THEN uiStep := 40; END_IF;
40: (* 初始化 40：确认 D5 仍在零位，具备来料检测条件后完成。 *)
IF F_At(aStatus[5], stRecipe.lrLengthDown) THEN uiStep := 1000; END_IF;
1000: (* 本支线完成，保持至 xExecute 撤销。 *) ;
ELSE xError := TRUE; udiErrorID := 4600;
END_CASE;
IF tonStep.Q THEN xError := TRUE; udiErrorID := 4600 + UINT_TO_UDINT(uiStep); END_IF;
END_IF;
xDone := xExecute AND (uiStep = 1000) AND NOT xError;
