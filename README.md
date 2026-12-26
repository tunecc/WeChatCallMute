# WeChatCallMute

微信通话静音：微信语音或视频通话时静音对方铃声。

- 无设置界面，安装即生效。
- 仅注入微信主程序（`com.tencent.xin` / `WeChat`）。
- roothide 单 `arm64e` 切片，支持 A12 及以上设备。

## 构建

需要 roothide-theos 与 Xcode iOS SDK：

```sh
./scripts/build_packages.sh
```

产物：`out/WeChatCallMute_1.0.0_roothide_arm64e.deb`

## 说明

仅支持微信 8.0.72（iOS 17.1 / roothide 实测）；其他微信版本未验证。
