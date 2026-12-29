# IO 调试与运行控制动作

## IO 调试

首次空环境的默认状态机提供三个 Modbus 输入，均位于 `modbus1` 保持寄存器的 bit0：

- 地址 0：启动，高有效、上升沿触发状态机事件 `start`，触发后自动复位。
- 地址 1：暂停，高有效、上升沿进入可恢复暂停；再次触发启动位继续。
- 地址 2：急停，高有效、上升沿硬停并锁存，必须在运行页复位后才能再次启动。

对应的模拟器寄存器布局、单轴地址和逐项配置见
[`default-workspace.md`](default-workspace.md)。

左侧导航栏「设备」分组提供「IO 调试」（需要 `io.configure` 权限）：

- 左侧列出全部输入绑定，实时显示 ON/OFF，可「强制 ON / OFF」直接调用
  `IoSignalRouter::applyDigitalInput()`，用于验证语义（启动/停止/恢复/光栅等）和状态机事件。
- 右侧列出 IO 输出映射，可手动置位/复位，走状态机页原有的 `writeIoOutput()` 路径。
- 下方是 Modbus 原始读写：选择连接、区域（保持/输入寄存器、线圈、离散输入）、地址和数量，
  支持读取和写入保持寄存器/线圈；结果和错误直接显示在页面内。

IO 调试是内容区页面，不改变映射配置，只模拟输入/输出和原始通信；它不依赖当前停留在
状态机页面，可从左侧导航直接进入。

## 停止/恢复运行的进入、退出动作

状态机工具栏新增「运行控制」：

- 停止进入动作：请求暂停时执行。
- 停止退出动作：从暂停状态继续前执行。
- 恢复进入动作：恢复执行时执行。
- 恢复退出动作：从运行状态暂停前执行。

执行顺序：

```text
暂停：ExecutionController.requestPause() → resumeExit → stopEntry
恢复：stopExit → resumeEntry → ExecutionController.requestResume()
停止语义：ExecutionController.stop() → resumeExit → stopEntry → StateMachineRunner.stop()
```

控制脚本通过 `StateMachineRunner::runControlAction()` 在动作线程异步执行，不阻塞 UI。
安全优先：**先完成停机/暂停，再执行停止动作**；停止动作失败不会影响停机。恢复动作
失败则不会恢复执行。

控制动作只建议用于 IO、寄存器、状态灯和日志等短操作。运动/相机等受
`ExecutionController` 门控的 API 在暂停态不会绕过门控，避免“停机后脚本又驱动设备”；
需要运动/相机动作时应放进正常状态机的状态动作，而不是停止/恢复控制动作。

## IO 语义与运行控制

IO 映射里的 pause/resume/stop 语义由状态机页接管，不再直接驱动执行器：

- pause 语义调用暂停编排（先暂停，再执行停止动作）；
- resume 语义调用恢复编排；
- stop 语义先立即停止执行器，再执行停止动作并最终停止状态机。

这样“按停止按钮亮黄灯”可以配置在“停止进入动作”里，既不会延迟停机，也不会因为脚本
错误而无法停机。

控制动作随状态机文档保存到 `controlActions` 字段，schemaVersion 为 7。
