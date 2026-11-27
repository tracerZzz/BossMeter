---@diagnostic disable: lowercase-global
name = "BossMeter"
description = "Boss战数据统计与可视化回顾面板：支持伤害输出、生存承伤、辅助治疗、资源消耗四大维度及外部模组自定义指标扩展。"
author = "BossMeter Team"
version = "0.1.0"

forumthread = ""

api_version = 10
dst_compatible = true

all_clients_require_mod = true
client_only_mod = false

-- icon_atlas = "modicon.xml"
-- icon = "modicon.tex"

server_filter_tags = { "bossmeter", "boss", "dps", "stats" }

configuration_options = {
    {
        name = "hud_indicator",
        label = "战斗中录制图标",
        hover = "是否在 Boss 战期间在屏幕角落显示精简的录制图标",
        options = {
            { description = "开启", data = true },
            { description = "关闭", data = false },
        },
        default = true,
    },
    {
        name = "toggle_key",
        label = "战报面板快捷键",
        hover = "用于手动打开或关闭战后数据回顾面板的快捷键",
        options = {
            { description = "K (默认)", data = "KEY_K" },
            { description = "F8", data = "KEY_F8" },
            { description = "F9", data = "KEY_F9" },
            { description = "F10", data = "KEY_F10" },
            { description = "B", data = "KEY_B" },
            { description = "P", data = "KEY_P" },
        },
        default = "KEY_K",
    },
    {
        name = "hud_position",
        label = "录制图标默认位置",
        hover = "战斗中录制图标的默认停靠位置（避开史诗血量条，进服后仍可左键拖动自定义）",
        options = {
            { description = "右上角 (推荐)", data = "top_right" },
            { description = "左上角", data = "top_left" },
            { description = "右下角", data = "bottom_right" },
            { description = "左下角", data = "bottom_left" },
            { description = "顶部居中", data = "top_center" },
        },
        default = "top_right",
    },
    {
        name = "history_limit",
        label = "最大保存记录数",
        hover = "最多保留最近多少场 Boss 战记录（滑动窗口机制，超出上限自动淘汰最早的记录；局内面板也可随时修改）",
        options = {
            { description = "10 场", data = 10 },
            { description = "20 场", data = 20 },
            { description = "30 场", data = 30 },
            { description = "50 场 (默认)", data = 50 },
            { description = "100 场", data = 100 },
            { description = "200 场", data = 200 },
        },
        default = 50,
    },
    {
        name = "combat_timeout",
        label = "脱战超时重置 (秒)",
        hover = "Boss 战无任何有效战斗事件超过该秒数后视为脱战结束",
        options = {
            { description = "15 秒", data = 15 },
            { description = "30 秒", data = 30 },
            { description = "60 秒", data = 60 },
        },
        default = 30,
    },
}
