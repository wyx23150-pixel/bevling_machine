(* 模块说明：对手动、初始化和自动请求统一执行软件互锁。禁止动作时改为停止，并报告最后一个被阻挡设备。 *)
FUNCTION_BLOCK FB_Interlocks
VAR_INPUT
	xPermit : BOOL; (* 整机当前允许发出动作的总许可；仍需继续满足各设备互锁。 *)
	xManualMode : BOOL; (* 当前处于手动模式；手动模式暂不做机构互锁，互锁只约束自动流程。 *)
	stRecipe : ST_Recipe; (* 待校验配方或上层传入的运行配方，字段含义见 ST_Recipe。 *)
	stReal : ST_RealDeviceSettings; (* 真实设备接管设置；预留输入，当前手动已默认不查互锁，判定未使用。 *)
    tViolationDelay : TIME := T#200MS; (* 机构违规确认时间；连续保持这么久才认定，避免过渡瞬间误报。 *)
	aRequest : ARRAY[1..24] OF ST_DeviceCommand; (* 初始化/手动/自动产生的原始请求，每周期先清空，再交互锁筛选。 *)
	aStatus : ARRAY[1..24] OF ST_DeviceStatus; (* 各设备的反馈数组 1..24，供判断忙、完成序号、故障和位置。 *)
END_VAR
VAR_OUTPUT
	aCommand : ARRAY[1..24] OF ST_DeviceCommand; (* 统一设备请求数组 1..24；子流程写请求，设备管理器执行。 *)
	uiBlockedDevice : UINT; (* 本扫描最后一个被互锁阻挡的设备索引；0 表示无阻挡，可结合设备状态排查。 *)
    xViolated : BOOL; (* 机构互锁违规已确认：总许可通过、但机构条件不满足，且持续超过确认时间。 *)
    uiViolatedDevice : UINT; (* 确认违规的设备索引；0 表示无。 *)
END_VAR
VAR
	i : INT; (* 本扫描数组遍历索引；含义及范围以当前 FOR 循环为准。 *)
	xAllowed : BOOL; (* 当前遍历设备的最终互锁允许结果。 *)
	xMotion : BOOL; (* 当前请求是否为点动或离开当前位置的定位，决定是否检查机构避让。 *)
	xKnifeUp : BOOL; (* G9 刀具处于提升端且设备无忙无故障。 *)
	xPressUp : BOOL; (* G1 下压机构处于抬起端且设备无忙无故障。 *)
	xClampOpen : BOOL; (* G8 夹爪处于打开端且设备无忙无故障。 *)
    xPermitOK : BOOL; (* 仅总许可结果；用来区分"许可没通过"和"机构条件不满足"。 *)
    xStructBlocked : BOOL; (* 本扫描是否有请求因机构条件被拒。 *)
    uiStructDevice : UINT; (* 最后一个因机构条件被拒的设备索引。 *)
    tonViolation : TON; (* 机构违规去抖定时器。 *)
END_VAR
FUNCTION_BLOCK FB_Interlocks
(* 以下为普通程序互锁；实际急停、门锁、失气等安全功能须由最终硬件方案实现。 *)
uiBlockedDevice:=0;
    xStructBlocked:=FALSE;
    uiStructDevice:=UINT#0;
xKnifeUp:=F_At(aStatus[17],0.0); xPressUp:=F_At(aStatus[9],0.0);
(* G8 极性：1 = 打开，0 = 夹紧（现场阀定义）；xClampOpen 的语义是「爪子是张开的」。 *)
xClampOpen:=F_At(aStatus[16],1.0);
FOR i:=1 TO 24 DO
    aCommand[i]:=aRequest[i];
    xPermitOK:=xPermit AND (i<>6);
    xAllowed:=xPermitOK;
    xMotion:=(aRequest[i].eAction=E_DeviceAction.Jog) OR
        ((aRequest[i].eAction=E_DeviceAction.Position) AND
        (ABS(aRequest[i].lrTarget-aStatus[i].lrPosition)>0.01));
    (* 手动模式暂不做机构互锁：单轴调试要求能独立动作，互锁只约束自动流程。
       手动下的硬干涉（D5 挡 D4 行程、平台旋转扫刀等）后续按调试情况逐条补回。
       xPermit 不受此影响，任何时候都要先满足。 *)
    IF xMotion AND NOT xManualMode THEN
        CASE i OF
        (* D4 左右轴横移之前，D5 定长上下必须已经降到零位：部分行程高度不够，抬起状态横移会撞。 *)
        4: xAllowed:=xAllowed AND F_At(aStatus[5],stRecipe.lrLengthDown);
        (* D8 平台旋转之前，盘刀和下压抬起、G3 侧推解除。 *)
        8: xAllowed:=xAllowed AND xKnifeUp AND xPressUp AND F_At(aStatus[11],0.0);
        (* G1 下压时，平台不得旋转，盘刀抬起且 D2 在回刀起点。 *)
        9:
            IF aRequest[i].lrTarget>0.5 THEN
                xAllowed:=xAllowed AND NOT aStatus[8].xBusy AND xKnifeUp AND F_At(aStatus[2],stRecipe.lrCutHome);
            ELSE
                (* 抬起前盘刀必须先抬起，否则刀还在工件里就松了压板。 *)
                xAllowed:=xAllowed AND xKnifeUp;
            END_IF
        (* G9 下刀时，下压到位、旋转停止、定长抬到避让高点、流利条下降、侧挡下降到低位让开。 *)
        17:
            IF aRequest[i].lrTarget>0.5 THEN
                xAllowed:=xAllowed AND F_At(aStatus[9],1.0) AND NOT aStatus[8].xBusy
                    AND F_At(aStatus[5],stRecipe.lrLengthUp) AND F_At(aStatus[12],0.0) AND F_At(aStatus[10],0.0);
            END_IF
        (* D2 正向切割需下压和盘刀下降到位且盘刀运行；回刀需盘刀抬起。 *)
        2:
            IF ((aRequest[i].eAction=E_DeviceAction.Position) AND (aRequest[i].lrTarget>stRecipe.lrCutHome+0.01))
               OR ((aRequest[i].eAction=E_DeviceAction.Jog) AND (aRequest[i].lrVelocity>0.0)) THEN
                xAllowed:=xAllowed AND F_At(aStatus[9],1.0) AND F_At(aStatus[17],1.0) AND aStatus[3].xActive;
            ELSE xAllowed:=xAllowed AND xKnifeUp;
            END_IF
        (* D7 机械手平移（真实轴）：进切割区的前提是刀和压板都已抬起。
            四种组合都允许横移，各自用途：
              两片都缩回（平台下方）——空爪在两件料之间移动，整机比料顶面低；
              只有下片升起（上方夹紧）——带料横移；
              只有上片升起 / 两片都升起——空爪打开着走。
            原来还要求「夹爪打开 或 下片在高位」，会把「两片都缩回」也拦住，
            而那个组合正好是空爪在平台下方通过的正常姿态，所以这里只判刀和压板。
            带料时不能降到低位由流程顺序保证：夹住后必须先到放置位、松开上片，才允许下片下降。 *)
        7:
            xAllowed:=xAllowed AND xKnifeUp AND xPressUp;
        (* G7 机械手升降：下降到低位只允许空爪，带料下降会刮到台面或料堆。 *)
        15:
            IF aRequest[i].lrTarget<0.5 THEN
                xAllowed:=xAllowed AND xClampOpen;
            END_IF
        (* G8 上片压下：两种组合都合法——下片在低位时是「空夹缩在平台下方」，
            下片在高位时是「顶在平台上方夹料」。所以不能要求 G7 的位置，只要求平移轴停稳。 *)
        16:
            IF aRequest[i].lrTarget<0.5 THEN
                xAllowed:=xAllowed AND NOT aStatus[7].xBusy;
            END_IF
        (* G3 侧推：只在「伸出」时判前提。缩回任何时候都放行，
           否则初始化第 20 步给 G3 发 0 会被自己这条互锁拦住。 *)
        11:
            IF aRequest[i].lrTarget>0.5 THEN
                (* 侧推必须先等压紧气缸抬起。压着料还去侧推就是别着料硬顶。 *)
                xAllowed:=xAllowed AND xPressUp;
                (* 气缸和滑台装在同一套机构上：滑台不在等待位时伸出，推的是空气，或者直接顶到别的东西。 *)
                xAllowed:=xAllowed AND F_At(aStatus[18],stRecipe.lrSidePushWait);
            END_IF
        (* D9 侧推滑台：动之前气缸必须先缩回、压紧气缸必须先抬起，否则就是拖着伸出的气缸走。 *)
        18:
            xAllowed:=xAllowed AND F_At(aStatus[11],0.0) AND xPressUp;
        END_CASE
    END_IF
    (* 互锁不满足则用 Stop 覆盖该设备请求；记录最后一个被阻挡编号，便于排查。 *)
    IF NOT xAllowed THEN
        IF aRequest[i].eAction<>E_DeviceAction.None THEN
            uiBlockedDevice:=INT_TO_UINT(i);
            (* 只有总许可通过时的拒绝才算机构违规；许可未通过已由 1001 等上报，不在这里重复。 *)
            IF xPermitOK THEN
                xStructBlocked:=TRUE;
                uiStructDevice:=INT_TO_UINT(i);
            END_IF
        END_IF
        aCommand[i].eAction:=E_DeviceAction.Stop;
    END_IF
END_FOR
tonViolation(IN:=xStructBlocked,PT:=tViolationDelay);
xViolated:=tonViolation.Q;
IF xViolated THEN uiViolatedDevice:=uiStructDevice; ELSE uiViolatedDevice:=UINT#0; END_IF
