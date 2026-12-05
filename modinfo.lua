---@diagnostic disable: lowercase-global
local is_zh = (locale == "zh" or locale == "zhr" or locale == "zht")

name = "BossMeter"
description = is_zh
    and "Boss战数据统计与可视化回顾面板：支持伤害输出、活跃DPS、生存承伤、护甲/坐骑减伤、死亡统计、治疗回血、消耗品与沃利大厨增益展示，内置中英文双语与局内个人设置。"
    or "Boss fight stats & post-combat review panel: tracks Damage, Active DPS, Damage Taken, Mitigation (armor & mounts), Deaths, Healing, Consumables, and Warly food buffs, with zh/en localization and in-panel local preferences."
author = "tracerZzz"
version = "1.0.0"

forumthread = ""

api_version = 10
dst_compatible = true

all_clients_require_mod = true
client_only_mod = false

icon_atlas = "modicon.xml"
icon = "modicon.tex"

server_filter_tags = { "bossmeter", "boss", "dps", "stats" }

configuration_options = {
    {
        name = "language",
        label = is_zh and "界面语言 / Language" or "Language",
        hover = is_zh and "模组界面语言（游戏物品与 Boss 名称始终优先使用游戏官方语言）" or "Mod UI language (game items & Boss names always follow official game strings)",
        options = {
            { description = is_zh and "跟随游戏 (自动)" or "Auto (Game Locale)", data = "auto" },
            { description = "简体中文", data = "zh" },
            { description = "English", data = "en" },
        },
        default = "auto",
    },
    {
        name = "hud_indicator",
        label = is_zh and "战斗中录制图标" or "In-Combat REC Badge",
        hover = is_zh and "是否在 Boss 战期间在屏幕角落显示精简的录制图标" or "Show a compact draggable REC badge during active Boss fights",
        options = {
            { description = is_zh and "开启" or "Enabled", data = true },
            { description = is_zh and "关闭" or "Disabled", data = false },
        },
        default = true,
    },
    {
        name = "toggle_key",
        label = is_zh and "战报面板快捷键" or "Review Panel Hotkey",
        hover = is_zh and "用于手动打开或关闭战后数据回顾面板的快捷键" or "Hotkey to toggle the post-combat review panel",
        options = {
            { description = is_zh and "K (默认)" or "K (Default)", data = "KEY_K" },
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
        label = is_zh and "录制图标默认位置" or "REC Badge Position",
        hover = is_zh and "战斗中录制图标的默认停靠位置（避开史诗血量条，进服后仍可左键拖动自定义）" or "Default anchor for the REC badge (can still be dragged freely in-game)",
        options = {
            { description = is_zh and "右上角 (推荐)" or "Top Right (Recommended)", data = "top_right" },
            { description = is_zh and "左上角" or "Top Left", data = "top_left" },
            { description = is_zh and "右下角" or "Bottom Right", data = "bottom_right" },
            { description = is_zh and "左下角" or "Bottom Left", data = "bottom_left" },
            { description = is_zh and "顶部居中" or "Top Center", data = "top_center" },
        },
        default = "top_right",
    },
    {
        name = "history_limit",
        label = is_zh and "最大保存记录数" or "Max Saved Reports",
        hover = is_zh and "最多保留最近多少场 Boss 战记录（滑动窗口机制，由服主配置决定，超出上限自动淘汰最早的记录）" or "Maximum number of Boss fight reports retained by the server (FIFO sliding window)",
        options = {
            { description = is_zh and "10 场" or "10 fights", data = 10 },
            { description = is_zh and "20 场" or "20 fights", data = 20 },
            { description = is_zh and "30 场" or "30 fights", data = 30 },
            { description = is_zh and "50 场 (默认)" or "50 fights (Default)", data = 50 },
            { description = is_zh and "100 场" or "100 fights", data = 100 },
            { description = is_zh and "200 场" or "200 fights", data = 200 },
        },
        default = 50,
    },
    {
        name = "combat_timeout",
        label = is_zh and "脱战超时重置 (秒)" or "Combat Timeout (sec)",
        hover = is_zh and "Boss 战无任何有效战斗事件超过该秒数后进入脱战待定状态" or "Seconds of inactivity before a Boss fight enters out-of-combat pause",
        options = {
            { description = is_zh and "15 秒" or "15s", data = 15 },
            { description = is_zh and "30 秒" or "30s", data = 30 },
            { description = is_zh and "60 秒" or "60s", data = 60 },
        },
        default = 30,
    },
    {
        name = "include_minibosses",
        label = is_zh and "记录常见小 Boss" or "Track Mini-Bosses",
        hover = is_zh and "是否记录树精守卫、蜘蛛女王、座狼、果蝇王等高频小 Boss（默认开启）" or "Include frequent mini-bosses such as Treeguard, Spider Queen, Varg, and Lord of the Fruit Flies",
        options = {
            { description = is_zh and "开启 (默认)" or "Enabled (Default)", data = true },
            { description = is_zh and "关闭 (仅大型 Boss)" or "Disabled (Major Bosses Only)", data = false },
        },
        default = true,
    },
    {
        name = "chat_notices",
        label = is_zh and "聊天栏战报提醒" or "Chat Fight Notices",
        hover = is_zh and "Boss 开战与结算时在玩家本地聊天栏显示提示（玩家也可在面板个人设置中独立开关）" or "Show local chat notices on Boss fight start/end (players can also toggle individually in-panel)",
        options = {
            { description = is_zh and "开启 (默认)" or "Enabled (Default)", data = true },
            { description = is_zh and "关闭" or "Disabled", data = false },
        },
        default = true,
    },
}
