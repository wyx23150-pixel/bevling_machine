(* 模块说明：将手动按钮转为统一设备请求。点动松开即取消；定位与回零请求保持到本次完成；D6 不调度。
   进入手动后必须先观察到一次全部按钮释放，否则不开放任何手动动作（见下方武装逻辑）。 *)
FUNCTION_BLOCK FB_ManualControl
VAR_INPUT
	xInManual : BOOL; (* 当前是否处于手动模式；模块内部还要观察到一次全部按钮释放才真正放行动作。 *)
	stReal : ST_RealDeviceSettings; (* 真实设备接管设置；真实编号的手动速度上限取 lrManualVelocityMax。 *)
	aManual : ARRAY[1..17] OF ST_ManualCommand; (* 各设备手动请求，索引 1..17；进入手动后先释放所有按钮再允许动作。 *)
END_VAR
VAR_IN_OUT
	aCommand : ARRAY[1..17] OF ST_DeviceCommand; (* 统一设备请求数组 1..17；子流程写请求，设备管理器执行。 *)
	aStatus : ARRAY[1..17] OF ST_DeviceStatus; (* 各设备的反馈数组 1..17，供判断忙、完成序号、故障和位置。 *)
	udiCounter : UDINT; (* 全机共享的动作序号计数器，通过引用传递；由 F_NextID 分配，0 不使用。 *)
END_VAR
VAR_OUTPUT
	uiRejectDevice : UINT; (* 本扫描最后一个手动拒绝设备索引；0 无，常见原因是冲突按钮或不支持该动作。 *)
END_VAR
VAR
	aPrev : ARRAY[1..17] OF ST_ManualCommand; (* 上扫描手动按钮快照；即使未放行仍更新，防止按住按钮切模式后被误作新上升沿。 *)
	aPending : ARRAY[1..17] OF ST_DeviceCommand; (* 手动定位或回零的锁存请求，直到本次命令完成；点动或运行优先时清除。 *)
	aRunID : ARRAY[1..17] OF UDINT; (* 各设备按住运行/点动时保持的序号，按钮释放后归零。 *)
	i : INT; (* 本扫描数组遍历索引；含义及范围以当前 FOR 循环为准。 *)
	lrVelocity : LREAL; (* 本扫描限幅后的手动速度，取绝对值限幅 0.1..100；反向点动时变为负值。 *)
	lrVelocityMax : LREAL; (* 本扫描速度上限；真实设备收紧到验证速度，防止全速冲出。 *)
	aPressedCount : ARRAY[1..17] OF UINT; (* 本扫描各设备按下的手动按钮个数；同一份清单同时供"全部已释放"和"多键冲突"判断。 *)
	xAllReleased : BOOL; (* 本扫描 17 台设备一个手动按钮都没按下。 *)
	xArmed : BOOL; (* 手动武装：进入手动后必须观察到一次全部释放才置位，离开手动即清除。 *)
	xEnabled : BOOL; (* 本扫描手动动作总放行 = 处于手动 AND 已武装。 *)
END_VAR
FUNCTION_BLOCK FB_ManualControl
(* 手动"先释放再放行"在本块内部完成。点动与连续运行都是电平型命令，若进手动时手上还按着，
   第一个扫描就会动作；所以必须先观察到一次全部按钮释放，才开放任何手动动作。
   本扫描的按钮统计只做一遍，同时供下面的"全部释放"和"多键冲突"两处使用。 *)
xAllReleased:=TRUE;
FOR i:=1 TO 17 DO
    aPressedCount[i]:=0;
    IF aManual[i].xJogPositive THEN aPressedCount[i]:=aPressedCount[i]+1; END_IF
    IF aManual[i].xJogNegative THEN aPressedCount[i]:=aPressedCount[i]+1; END_IF
    IF aManual[i].xMove THEN aPressedCount[i]:=aPressedCount[i]+1; END_IF
    IF aManual[i].xRun THEN aPressedCount[i]:=aPressedCount[i]+1; END_IF
    IF aManual[i].xHome THEN aPressedCount[i]:=aPressedCount[i]+1; END_IF
    IF aPressedCount[i]>0 THEN xAllReleased:=FALSE; END_IF
END_FOR
(* 武装：离开手动立即撤销；在手动里观察到一次全释放才置位，且置位后保持。 *)
IF NOT xInManual THEN xArmed:=FALSE;
ELSIF xAllReleased THEN xArmed:=TRUE;
END_IF
xEnabled:=xInManual AND xArmed;
(* 每扫描重新判断按钮冲突；无合法请求的设备由整机统一撤销动作。 *)
uiRejectDevice:=0;
FOR i:=1 TO 17 DO
    IF NOT xEnabled THEN
        aPending[i].eAction:=E_DeviceAction.None;
        aRunID[i]:=0;
    ELSIF i<>6 THEN
        (* 先撤销本设备请求，只有命中合法按钮时才在下面重新写入。否则松开点动后，
           上一扫描的 Jog 会一直残留在共享请求数组里，真实轴靠 None/Stop 停止的逻辑永远等不到。 *)
        aCommand[i]:=F_Command(E_DeviceAction.None,0,0.0,0.0);
        (* 真实设备的手动速度上限由 lrManualVelocityMax 决定（默认 200）；实际速度取 aManual[i].lrVelocity 与之较小者。 *)
        lrVelocityMax:=100.0;
        IF stReal.axRealDevice[i] THEN
            (* 新字段在未重新初始化的旧下载里可能为 0；兜底 100，避免手动速度变 0 表现为不动作 *)
            lrVelocityMax:=100.0;
            IF stReal.lrManualVelocityMax>0.1 THEN lrVelocityMax:=LIMIT(0.1,stReal.lrManualVelocityMax,200.0); END_IF
        END_IF
        IF i=8 THEN
            (* D8 平台旋转轴（主轴）手动默认 3、限速 5；请求值超过上限时按默认 3 走，不要直接跳到 5。 *)
            lrVelocityMax:=5.0;
            lrVelocity:=3.0;
            IF ABS(aManual[i].lrVelocity)<=lrVelocityMax THEN
                lrVelocity:=LIMIT(0.1,ABS(aManual[i].lrVelocity),lrVelocityMax);
            END_IF
        ELSE
            lrVelocity:=LIMIT(0.1,ABS(aManual[i].lrVelocity),lrVelocityMax);
        END_IF
        (* 任意两个手动按钮同时按下都算冲突：正反点动、点动与定位/运行/回零、定位与运行/回零、运行与回零。 *)
        IF aPressedCount[i]>1 THEN
            uiRejectDevice:=INT_TO_UINT(i); aPending[i].eAction:=E_DeviceAction.None;
        (* 点动电平控制，只支持 D2/D4/D5/D7/D8；速度符号决定方向，松开后不保持点动。 *)
        ELSIF aManual[i].xJogPositive OR aManual[i].xJogNegative THEN
            aPending[i].eAction:=E_DeviceAction.None;
            IF aRunID[i]=0 THEN aRunID[i]:=F_NextID(udiCounter); END_IF
            IF aManual[i].xJogNegative THEN lrVelocity:=-lrVelocity; END_IF
            IF (i=2) OR (i=4) OR (i=5) OR (i=7) OR (i=8) THEN
                aCommand[i]:=F_Command(E_DeviceAction.Jog,aRunID[i],0.0,lrVelocity);
            ELSE uiRejectDevice:=INT_TO_UINT(i);
            END_IF
        (* 连续运行电平控制，仅允许皮带、盘刀、喷油和吹气；盘刀接真实轴后走 FB_RealAxis 的 Run 相位。 *)
        ELSIF aManual[i].xRun THEN
            aPending[i].eAction:=E_DeviceAction.None;
            IF (i=1) OR (i=3) OR (i=13) OR (i=14) THEN
                IF aRunID[i]=0 THEN aRunID[i]:=F_NextID(udiCounter); END_IF
                aCommand[i]:=F_Command(E_DeviceAction.Run,aRunID[i],0.0,lrVelocity);
            ELSE uiRejectDevice:=INT_TO_UINT(i);
            END_IF
        (* 回零：上升沿锁存一次请求，之后每扫描重发直到完成；真实轴 D2/D8，D4 为仿真但保留入口。
           D3 盘刀是连续旋转主轴，只做 Run 不做回零，因此不在本白名单内。
           D4 定长左右与 D5 定长上下都是真实轴，必须能单轴回零，否则绝对定位报 2002。
           这里不能像点动那样在分支开头清 aPending —— 回零是保持型动作，清了就只剩一个扫描周期，
           设备刚接收就会被下一扫描的 None 撤销，表现为「下发了但不动」。 *)
        ELSIF aManual[i].xHome THEN
            aRunID[i]:=0;
            IF (i=2) OR (i=4) OR (i=5) OR (i=8) THEN
                IF NOT aPrev[i].xHome THEN
                    aPending[i]:=F_Command(E_DeviceAction.Home,F_NextID(udiCounter),0.0,0.0);
                END_IF
                IF aPending[i].eAction<>E_DeviceAction.None THEN
                    aCommand[i]:=aPending[i];
                    IF F_Done(aStatus[i],aPending[i].udiID) THEN aPending[i].eAction:=E_DeviceAction.None; END_IF
                END_IF
            ELSE
                (* 不支持的编号：清掉可能从定位继承来的请求，避免继续执行上一个动作。 *)
                uiRejectDevice:=INT_TO_UINT(i);
                aPending[i].eAction:=E_DeviceAction.None;
            END_IF
        ELSE
            aRunID[i]:=0;
            (* 定位仅在按钮上升沿锁存目标和序号，然后持续等待本次完成。 *)
            IF aManual[i].xMove AND NOT aPrev[i].xMove THEN
                IF (i<>1) AND (i<>3) AND (i<>13) AND (i<>14) THEN
                    aPending[i]:=F_Command(E_DeviceAction.Position,F_NextID(udiCounter),aManual[i].lrTarget,lrVelocity);
                ELSE uiRejectDevice:=INT_TO_UINT(i);
                END_IF
            END_IF
            IF aPending[i].eAction<>E_DeviceAction.None THEN
                aCommand[i]:=aPending[i];
                IF F_Done(aStatus[i],aPending[i].udiID) THEN aPending[i].eAction:=E_DeviceAction.None; END_IF
            END_IF
        END_IF
    END_IF
    (* 禁用时仍同步按钮快照，避免按住定位按钮切入手动后产生虚假的新上升沿。 *)
    aPrev[i]:=aManual[i];
END_FOR
