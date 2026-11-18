(* 模块说明：切割前避让支线 R。等 G3 侧推气缸缩回到位后，把侧推滑台 D9 退到避让位。
   与 P 支线（定长避让）、Q 支线（流利条/侧推/侧挡避让）并行执行，不占 D4 横移那 9 秒的节拍。
   必须先等 G3 缩回：气缸和滑台装在同一套机构上，拖着伸出的气缸走滑台就是硬撞。
   错误码约定：非法步骤码 5200，动作超时码 = 5200 + uiStep。
   基码取 5200 而不是 4xxx，是因为 4100..4800 已被各支线占满，而 4800+主步号最多到 4920，
   再用 4900 会和「自动主流程某步超时」撞码。 *)
FUNCTION_BLOCK FB_ClearPush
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
    udiErrorID : UDINT; (* 非法步骤码 5200；动作超时码=5200+uiStep，可据此定位本支线等待点。 *)
    uiStep : UINT; (* 当前子步骤：0 待机，10 等 G3 缩回到位，20 D9 到避让位，1000 完成。 *)
END_VAR
VAR
    uiPrevStep : UINT := 65535; (* 上扫描步骤，用于判断本扫描是否刚进入新步骤。 *)
    udiToken : UDINT; (* 本步骤专用动作序号；同一步中的设备共用该号，以排除旧完成信号。 *)
    xEntry : BOOL; (* 本扫描为新步骤入口；用于分配新序号并复位步骤超时计时。 *)
    tonStep : TON; (* 步骤超时定时器；进入新步骤时复位，超时错误码由模块及当前步号组成。 *)
END_VAR
FUNCTION_BLOCK FB_ClearPush
(* 执行许可撤销即复位；步骤入口换新序号，每步等待本次动作完成，超时码=模块基码+步号。 *)
IF NOT xExecute THEN uiStep := 0; xError := FALSE; udiErrorID := 0; END_IF;
xEntry := uiStep <> uiPrevStep;
IF xEntry THEN udiToken := F_NextID(udiCounter); END_IF;
uiPrevStep := uiStep;
tonStep(IN := xExecute AND (uiStep > 0) AND (uiStep < 1000) AND NOT xEntry, PT := stRecipe.tStepTimeout);
IF xExecute AND NOT xError THEN
CASE uiStep OF
0: (* 待机；许可有效时进入首个动作。 *) uiStep := 10;
10: (* R010 等 Q 支线把 G3 侧推气缸缩回到位。
       这里只判到位，不发命令：G3 的命令归 Q 支线，两路都发就成了两个写者。 *)
IF F_At(aStatus[11], 0.0) THEN uiStep := 20; END_IF;
20: (* R020 侧推滑台 D9 退到避让位，让开后续旋转与切割。
       互锁层还会再确认一次「G3 已缩回且 G1 未下压」，这里不重复判。 *)
aCommand[18] := F_Command(E_DeviceAction.Position, udiToken, stRecipe.lrSidePushClear, stRecipe.lrSidePushVelocity);
IF F_Done(aStatus[18], udiToken) THEN uiStep := 1000; END_IF;
1000: (* 本支线完成，保持至 xExecute 撤销。 *) ;
ELSE xError := TRUE; udiErrorID := 5200;
END_CASE;
IF tonStep.Q THEN xError := TRUE; udiErrorID := 5200 + UINT_TO_UDINT(uiStep); END_IF;
END_IF;
xDone := xExecute AND (uiStep = 1000) AND NOT xError;
