# 验价尺数据校验

重用验价尺的数据完整性规则，报告完整核验、部分核验和未核验的记录数，并给出要达到指定记录数和完整核验比例还缺多少。边界用整数精确计算，部分核验不计入完整核验比例。

模块依赖验价尺 0.3.6，可传入调用侧自己的 `Array[ToolPricing]`。任何台账错误都会阻止就绪。示例使用公开依赖随附的台账，输出用于展示接口。

```sh
moon test --target native
moon test --target js
moon test --target wasm-gc
moon run example
```
