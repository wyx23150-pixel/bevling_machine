(* 模块说明：真实设备接管与调试旁路设置。默认接管 2、3、4、5、6、7、8、9、17、18 十台（已验证的轴、光电与气缸），其余仍走仿真。 *)
TYPE ST_RealDeviceSettings :
STRUCT
axRealDevice : ARRAY[1..24] OF BOOL :=
    [FALSE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, TRUE,
     TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE];
    (* 逐台接管开关：TRUE = 该编号走真实硬件，FALSE = 走仿真。默认 2/3/4/5/6/7/8/9/17/18 为 TRUE。
    每次上电或完整下载都会回到这个组合；要临时关某一台，在线改位即可，但重启后恢复。
    索引对照（与 GVL_DeviceIds 的对照表完全一致，换算规则：D1..D8 直接等于索引，G 编号+8=索引，D9 起 D 编号+9=索引）：
      1=D1 送料皮带    2=D2 切割走刀    3=D3 盘刀旋转    4=D4 定长左右
      5=D5 定长上下    6=D6 定长光电    7=D7 机械手平移   8=D8 平台旋转
      9=G1 下压       10=G2 侧挡升降   11=G3 侧推       12=G4 流利条升降
      13=G5 喷油      14=G6 吹气       15=G7 机械手升降  16=G8 机械手夹爪
      17=G9 盘刀升降  18=D9 侧推滑台   19..24=预留空位（保持 FALSE，且 aConfig 类型为 Unused，不参与调度）
    本版本实现真实适配的编号：2、3、4、5、7、8、18（真实轴）、6（真实光电）
    与 9、10、11、12、15、16、17（真实气缸）。
    其中 9（G1 下压）是左右双压板，共 4 个限位、2 路阀，设备索引仍按 1 个计；
    10（G2 侧挡）是 300/450/600 三缸一组，共 6 个限位、3 路阀，索引同样按 1 个计；
    11（G3 侧推）、15（G7 升降）、16（G8 夹爪）都是单边传感器，只装回位端，
    程序用 FB_RealCylinder 的退让模式反推动作端；12（G4 流利条）是双端传感器，走默认两端判定。
    10、11、12、15、16 现场已接线，但**当前默认按仿真跑**；调试时把对应位改成 TRUE 即可接管，
    不需要改流程或互锁，它们的状态语义与仿真完全一致。
    1（D1 送料皮带）适配已实现，当前同样按现场要求关闭接管。
    其余编号置 TRUE 会立即报 3002，不会被静默当仿真跑。
    改本数组会让整机强制回 Stopped 并要求重新初始化，见 FB_Machine 的 wRealMask 变化检测。 *)
xInterlockBypass : BOOL; (* 预留：手动模式已默认不做机构互锁，本开关当前不影响判定；后续手动按需补互锁时再用。 *)
xSafetyBypass : BOOL; (* 安全许可旁路一级开关；默认 FALSE，必须与二级同时置位才生效。 *)
xSafetyBypassConfirm : BOOL; (* 安全许可旁路二级确认；默认 FALSE，防止误点单开关就旁路。 *)
xUseRealMaterial : BOOL := TRUE; (* TRUE 使用真实定长光电（设备 6）的到位信号；FALSE 继续由 FB_SimPlant 产生来料。 *)
tHomeTimeout : TIME := T#30S; (* 单轴回零超时；超时报 2004，防止找不到原点时无限等待。 *)
lrManualVelocityMax : LREAL := 200.0; (* 手动模式速度上限，mm/s（旋转轴为每秒角度）；放在结构体末尾，避免新增字段让已有在线变量错位。 *)
END_STRUCT
END_TYPE
