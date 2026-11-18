(* 模块说明：并行执行 P/Q/R 三路避让；三路都完成才继续，任一路故障向主流程报告。 *)
FUNCTION_BLOCK FB_ClearanceUnit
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
    udiErrorID : UDINT; (* 错误码；0 表示无错误，设备或流程发生异常时赋值。 *)
    uiLengthStep : UINT; (* 定长支线当前步骤，供监控定位等待点。 *)
    uiTransferStep : UINT; (* 流利条/侧推/侧挡支线当前步骤，供监控定位等待点。 *)
    uiPushStep : UINT; (* 侧推滑台支线当前步骤，供监控定位等待点。 *)
END_VAR
VAR
    fbLength : FB_ClearLength; (* P 支线：D5 降到零位、D4 移到避让位、D5 再抬到高点。 *)
    fbTransfer : FB_ClearTransfer; (* 切割前流利条/侧推/侧挡避让支线。 *)
    fbPush : FB_ClearPush; (* R 支线：等 G3 缩回后把侧推滑台 D9 退到避让位。 *)
END_VAR
FUNCTION_BLOCK FB_ClearanceUnit
(* P/Q/R 三路同一扫描使能；xDone 使用 AND，任一路未完成均不得继续。
   R 支线内部会先等 Q 支线的 G3 缩回到位，所以这两路并不是完全独立，但也不互相阻塞。 *)
fbLength(xExecute:=xExecute,stRecipe:=stRecipe,aCommand:=aCommand,aStatus:=aStatus,udiCounter:=udiCounter);
fbTransfer(xExecute:=xExecute,stRecipe:=stRecipe,aCommand:=aCommand,aStatus:=aStatus,udiCounter:=udiCounter);
fbPush(xExecute:=xExecute,stRecipe:=stRecipe,aCommand:=aCommand,aStatus:=aStatus,udiCounter:=udiCounter);
xDone := fbLength.xDone AND fbTransfer.xDone AND fbPush.xDone;
xError := fbLength.xError OR fbTransfer.xError OR fbPush.xError;
udiErrorID := MAX(fbLength.udiErrorID,MAX(fbTransfer.udiErrorID,fbPush.udiErrorID));
uiLengthStep := fbLength.uiStep; uiTransferStep := fbTransfer.uiStep; uiPushStep := fbPush.uiStep;
