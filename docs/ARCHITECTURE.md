# M1 音频路径

SwiftUI 调试面板通过 Controller 串行队列驱动唯一 Session。HAL.swift 读取默认设备及进程对象。Session.swift 在当前输出上创建排除自身的 mutedWhenTapped Tap，以输出 UID 和实际 Tap UID 创建私有聚合设备。核对主时钟、子设备、流起始声道、格式和通道配置后才注册一个 IOProc。

PCMAdapter.cpp 的回调先清零输出，检查帧数和边界，仅从指定 Tap 缓冲读取左右样本，乘以共享的平滑固定增益，写入聚合设备的真实输出。控制队列读取原子心跳和错误数。停止、启动失败和退出共用逆序清理。有效回调仅代表缓冲区结构正确，不能证明系统授予权限或可闻输出正常。
