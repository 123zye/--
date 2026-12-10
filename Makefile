# 常用命令的快捷入口。macOS 上 `make ipa`，Windows 上直接跑 python 脚本。

.PHONY: project ipa unsigned check companion icon tweak

## 生成 Xcode 工程（需要 xcodegen）
project:
	xcodegen generate

## 签名并导出 .ipa（需要 TEAM_ID）
ipa:
	bash scripts/build_ipa.sh

## 打包不签名的 .ipa
unsigned:
	bash scripts/build_ipa.sh --unsigned

## 静态自检 + 桌面桥接协议自检（不需要 Xcode）
check:
	python3 scripts/validate.py
	python3 Companion/ghostroute_agent.py --selftest

## 启动桌面桥接
companion:
	python3 Companion/ghostroute_agent.py --info
	python3 Companion/ghostroute_agent.py

## 重新生成 App 图标
icon:
	python3 Tools/make_icon.py

## 编译越狱插件（需要 Theos）
tweak:
	$(MAKE) -C Tweaks/GhostRouteHook package
