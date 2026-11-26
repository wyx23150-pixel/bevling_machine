(* 模块说明：加工配方。初始化和自动启动时校验并复制到运行配方，避免运行中参数变化影响当前工序。 *)
TYPE ST_Recipe :
STRUCT
uiMaterialModel : UINT := 300; (* 料型选择，仅支持 300/450/600，对应 G2 三个侧挡气缸；不是位移。 *)
lrCutHome : LREAL := 10.0; (* D2 切割起点，也是回刀终点；切割终点 = 该位置 + lrCutLength。 *)
lrCutLength : LREAL := 900.0; (* D2 本次切割行程；配合 lrCutHome=10 得到终点 910。 *)
lrCutVelocity : LREAL := 200.0; (* D2 切割进给速度，mm/s；900mm 约 5 秒走完。 *)
lrReturnVelocity : LREAL := 100.0; (* D2 回刀速度，mm/s；回刀行程长，与切割速度分开设置。 *)
lrPositionVelocity : LREAL := 10.0; (* 其余定位动作的公共请求速度，当前为仿真示例。 *)
lrBeltVelocity : LREAL := 10.0; (* D1 皮带运行速度请求，当前未换算到实际驱动器单位。 *)
lrSpindleVelocity : LREAL := 50.0; (* D3 盘刀运行速度请求，mm/s；不是已标定的实际转速。自动切割默认 50。 *)
lrLengthPosition : LREAL := 300.0; (* D4 定长左右轴的工作位置，mm；料到位即在此处被光电检测到。 *)
lrLengthClear : LREAL := 600; (* D4 定长左右轴的切割前避让位置，mm；与工作位置隔开一段行程。 *)
lrRotateAngle : LREAL := 30; (* D8 平台旋转目标角度，示例范围为正负 360，实机角度单位待标定。 *)
(* ===== 以下三个字段已废弃（2026-11-20 机械手改两次夹取流程后不再使用），保留只为不让后续字段位移。 ===== *)
lrGripperFront : LREAL := 100.0; (* 废弃：旧单次取料的前进位置，改用 lrGripPick1/Pick2。 *)
lrGripperPull : LREAL := 200.0; (* 废弃：旧夹紧后拉料位置，改用 lrGripDrop1/Drop2。 *)
lrGripperBack : LREAL := 50.0; (* 废弃：旧松开后的后退位置，改用 lrGripApproach 偏移。 *)
lrGripperHome : LREAL := 0.0; (* D7 机械手平移的回位（原位）坐标，mm；初始化与每轮收尾都回到这里。 *)
tSpray : TIME := T#300MS; (* 收尾支线 A 的喷油保持时间；该步结束后撤销喷油请求。 *)
tStepTimeout : TIME := T#30S; (* 单动作步骤超时时间；正常送料等料阶段不套用此超时。 *)
tCutTimeout : TIME := T#30S; (* D2 切割步专用超时，独立于 tStepTimeout；加在结构体末尾，避免新增字段让已有在线变量错位。 *)
lrLengthVelocity : LREAL := 150.0; (* D4 定长左右轴自动模式速度，mm/s；轴上限 aConfig[4].lrMaxVelocity=300，300mm 到 1000mm 约 5 秒。 *)
lrLengthLiftVelocity : LREAL := 15.0; (* D5 定长上下轴自动模式速度，mm/s；行程 0..100mm，约 7 秒。 *)
lrLengthDown : LREAL := 5; (* D5 定长上下轴的零位/检测位，mm；左右轴横移前必须先回到该位置。 *)
lrLengthUp : LREAL := 100.0; (* D5 定长上下轴的机械手避让抬起位，mm；只在机械手动作期间保持。 *)
lrSidePushWait : LREAL := 300.0; (* D9 侧推滑台等待位，mm；送料与侧推气缸动作时停在这里。 *)
lrSidePushClear : LREAL := 400.0; (* D9 侧推滑台避让位，mm；侧推气缸缩回后滑台退到这里，让开切割与旋转。
    实机行程只有约 470mm，退过 470 会撞限位传感器，所以避让位取 400（离等待位 300 只差 100mm）。 *)
lrSidePushVelocity : LREAL := 150.0; (* D9 侧推滑台定位速度，mm/s；100mm 行程约 0.7 秒。 *)
(* ===== 机械手 D7 两次夹取流程（2026-11-20）=====
   全部为 D7 平移轴坐标，单位 mm，行程 0..1000（aConfig[7].lrMaxPosition）。
   数值均为占位未标定值，现场按实际机构对；四个位置必须互不相同，校验见 F_RecipeValid。 *)
lrGripPick1 : LREAL := 100.0; (* 夹取位 1：第一次夹取的位置。 *)
lrGripPick2 : LREAL := 300.0; (* 夹取位 2：第二次夹取的位置。 *)
lrGripDrop1 : LREAL := 500.0; (* 放置位 1：第一次放料的位置。 *)
lrGripDrop2 : LREAL := 800.0; (* 放置位 2：第二次放料的位置。 *)
lrGripApproach : LREAL := 100.0; (* 接近偏移量，mm；放料后从放置位1后退这么多、取料前在夹取位2前这么多待位。 *)
lrGripVelocity : LREAL := 200.0; (* D7 平移速度，mm/s；轴上限 aConfig[7].lrMaxVelocity=500。
    不能复用 lrPositionVelocity（10mm/s），1m 行程会跑 100 秒，直接超过 tStepTimeout 报 44xx。 *)
tPostTimeout : TIME := T#60S; (* 收尾总步骤（PostCut）超时，独立于 tStepTimeout。
    收尾要串行做完抬刀、抬压和机械手 22 步，再并行等回刀与定长复位，
    D7 平移累计约 9 秒、气缸每步 1 秒确认、G4 盲走两步各 2 秒，30 秒会顶穿（实测报 4910）。
    加在结构体末尾，避免新增字段让已有在线变量错位。 *)
END_STRUCT
END_TYPE
