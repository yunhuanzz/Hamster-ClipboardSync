#!/usr/bin/env python3
"""Deterministic generator & strict validator for Tools/qizi-eval/corpus_v1.jsonl (2,000 cases).

Stratified quotas (frozen v1):
  A. 短码高频 (1–2 keys)                 : 200
  B. 日常双字/三字词 (4 domains × 125)    : 500
  C. 日常中短整句 (4–8 CJK chars)         : 600
  D. 长对话整句 (5 anchors + 295 9–18ch)  : 300
  E. 容错与模糊音 (5 noise/fuzzy types)    : 200
  F. 交互状态机脚本 (6 UX scenarios)       : 200
  TOTAL                                   : 2,000
"""

from __future__ import annotations

import json
import random
import sys
from pathlib import Path
from typing import Dict, List, Sequence, Set, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
SHARED_SUPPORT = REPO_ROOT / "Resources/SharedSupport"

T9_MAP = {
    "a": "2", "b": "2", "c": "2",
    "d": "3", "e": "3", "f": "3",
    "g": "4", "h": "4", "i": "4",
    "j": "5", "k": "5", "l": "5",
    "m": "6", "n": "6", "o": "6",
    "p": "7", "q": "7", "r": "7", "s": "7",
    "t": "8", "u": "8", "v": "8",
    "w": "9", "x": "9", "y": "9", "z": "9",
}

# Physical 3x3 T9 keypad adjacency matrix (keys 2..9)
T9_NEIGHBORS: Dict[str, List[str]] = {
    "2": ["3", "5"],
    "3": ["2", "6"],
    "4": ["5", "7"],
    "5": ["2", "4", "6", "8"],
    "6": ["3", "5", "9"],
    "7": ["4", "8"],
    "8": ["5", "7", "9"],
    "9": ["6", "8"],
}


def py_to_t9(py: str) -> str:
    return "".join(T9_MAP[c] for c in py.lower() if c in T9_MAP)


def is_cjk(ch: str) -> bool:
    code = ord(ch)
    return 0x4E00 <= code <= 0x9FFF


# ==============================================================================
# Rime-native Pinyin Annotator (backed by 8105 + base + ext + polyphone overrides)
# ==============================================================================

# Context-sensitive multi-character overrides (handles tricky polyphones accurately)
PHRASE_PINYIN_OVERRIDES: Dict[str, str] = {
    "卡不卡": "ka bu ka",
    "卡顿": "ka dun",
    "卡住": "ka zhu",
    "卡死": "ka si",
    "有点卡": "you dian ka",
    "太卡了": "tai ka le",
    "不太卡": "bu tai ka",
    "不卡": "bu ka",
    "不怎么卡": "bu zen me ka",
    "特别卡": "te bie ka",
    "有点儿卡": "you dian er ka",
    "挑外卖": "tiao wai mai",
    "挑一下": "tiao yi xia",
    "挑个": "tiao ge",
    "挑选": "tiao xuan",
    "便宜": "pian yi",
    "不便宜": "bu pian yi",
    "挺便宜": "ting pian yi",
    "太便宜": "tai pian yi",
    "便宜点": "pian yi dian",
    "方便": "fang bian",
    "不方便": "bu fang bian",
    "挺方便": "ting fang bian",
    "很方便": "hen fang bian",
    "顺便": "shun bian",
    "随便": "sui bian",
    "银行卡": "yin hang ka",
    "信用卡": "xin yong ka",
    "借记卡": "jie ji ka",
    "社保卡": "she bao ka",
    "医保卡": "yi bao ka",
    "存储卡": "cun chu ka",
    "读卡器": "du ka qi",
    "声卡": "sheng ka",
    "显卡": "xian ka",
    "打卡": "da ka",
    "刷卡": "shua ka",
    "办卡": "ban ka",
    "行业": "hang ye",
    "银行": "yin hang",
    "同行": "tong hang",
    "一行": "yi hang",
    "换行": "huan hang",
    "换行符": "huan hang fu",
    "不行": "bu xing",
    "都行": "dou xing",
    "还行": "hai xing",
    "可以行": "ke yi xing",
    "行驶证": "xing shi zheng",
    "行李箱": "xing li xiang",
    "出行": "chu xing",
    "运行": "yun xing",
    "执行": "zhi xing",
    "进行": "jin xing",
    "行动": "xing dong",
    "重新": "chong xin",
    "重启": "chong qi",
    "重装": "chong zhuang",
    "重输": "chong shu",
    "重复": "chong fu",
    "重要": "zhong yao",
    "重点": "zhong dian",
    "重视": "zhong shi",
    "严重": "yan zhong",
    "保重": "bao zhong",
    "体重": "ti zhong",
    "长度": "chang du",
    "长句": "chang ju",
    "长期": "chang qi",
    "长假": "chang jia",
    "长一点": "chang yi dian",
    "时间长": "shi jian chang",
    "多长时间": "duo chang shi jian",
    "成长": "cheng zhang",
    "增长": "zeng zhang",
    "组长": "zu zhang",
    "队长": "dui zhang",
    "店长": "dian zhang",
    "调休": "tiao xiu",
    "调整": "tiao zheng",
    "调试": "tiao shi",
    "空调": "kong tiao",
    "低调": "di diao",
    "调查": "diao cha",
    "调度": "diao du",
    "睡觉": "shui jiao",
    "午觉": "wu jiao",
    "觉得": "jue de",
    "感觉": "gan jue",
    "睡觉了": "shui jiao le",
    "音乐": "yin yue",
    "快乐": "kuai le",
    "可乐": "ke le",
    "游乐场": "you le chang",
    "乐意": "le yi",
    "数据": "shu ju",
    "数据线": "shu ju xian",
    "数字": "shu zi",
    "数量": "shu liang",
    "少数": "shao shu",
    "大多数": "da duo shu",
    "人数": "ren shu",
    "分数": "fen shu",
    "数一下": "shu yi xia",
    "差不多": "cha bu duo",
    "出差": "chu chai",
    "差一点": "cha yi dian",
    "差距": "cha ju",
    "差别": "cha bie",
    "好差": "hao cha",
    "很差": "hen cha",
    "还得": "hai dei",
    "得去": "dei qu",
    "得等": "dei deng",
    "得先": "dei xian",
    "得看": "dei kan",
    "得托运": "dei tuo yun",
    "得停到": "dei ting dao",
    "得导": "dei dao",
    "得对": "dei dui",
    "记得把": "ji de ba",
    "盲调": "mang tiao",
    "记得": "ji de",
    "舍不得": "she bu de",
    "来得及": "lai de ji",
    "怪不得": "guai bu de",
    "难得": "nan de",
    "值得": "zhi de",
    "得到": "de dao",
    "还得再": "hai dei zai",
    "看着": "kan zhe",
    "等着": "deng zhe",
    "拿着": "na zhe",
    "带着": "dai zhe",
    "跟着": "gen zhe",
    "坐着": "zuo zhe",
    "站着": "zhan zhe",
    "躺着": "tang zhe",
    "睡着": "shui zhao",
    "着急": "zhao ji",
    "不着急": "bu zhao ji",
    "找不着": "zhao bu zhao",
    "着凉": "zhao liang",
    "还有": "hai you",
    "还是": "hai shi",
    "还没": "hai mei",
    "还能": "hai neng",
    "还要": "hai yao",
    "还在": "hai zai",
    "还好": "hai hao",
    "还可以": "hai ke yi",
    "还不": "hai bu",
    "还得": "hai dei",
    "还给": "huan gei",
    "还钱": "huan qian",
    "归还": "gui huan",
    "退换货": "tui huan huo",
    "还款": "huan kuan",
    "都是": "dou shi",
    "都有": "dou you",
    "都能": "dou neng",
    "都会": "dou hui",
    "都要": "dou yao",
    "都在": "dou zai",
    "都没": "dou mei",
    "都不": "dou bu",
    "都挺": "dou ting",
    "都快": "dou kuai",
    "都说": "dou shuo",
    "都去": "dou qu",
    "都买": "dou mai",
    "都行": "dou xing",
    "成都": "cheng du",
    "首都": "shou du",
    "什么": "shen me",
    "怎么": "zen me",
    "这么": "zhe me",
    "那么": "na me",
    "多么": "duo me",
    "要么": "yao me",
    "了解": "liao jie",
    "受不了": "shou bu liao",
    "忘不了": "wang bu liao",
    "干不了": "gan bu liao",
    "走不了": "zou bu liao",
    "去不了": "qu bu liao",
    "来不了": "lai bu liao",
    "发不了": "fa bu liao",
    "用不了": "yong bu liao",
    "吃不了": "chi bu liao",
    "看不了": "kan bu liao",
    "打不了": "da bu liao",
    "开不了": "kai bu liao",
    "进不了": "jin bu liao",
    "头发": "tou fa",
    "理发店": "li fa dian",
    "干活": "gan huo",
    "干嘛": "gan ma",
    "干什么": "gan shen me",
    "干洗店": "gan xi dian",
    "饼干": "bing gan",
    "干净": "gan jing",
    "干燥": "gan zao",
    "以为": "yi wei",
    "因为": "yin wei",
    "为什么": "wei shen me",
    "认为": "ren wei",
    "成为": "cheng wei",
    "作为": "zuo wei",
    "为了": "wei le",
    "请假": "qing jia",
    "放假": "fang jia",
    "年假": "nian jia",
    "假期": "jia qi",
    "休假": "xiu jia",
    "病假": "bing jia",
    "事假": "shi jia",
    "有空": "you kong",
    "没空": "mei kong",
    "抽空": "chou kong",
    "空白": "kong bai",
    "空间": "kong jian",
    "空气": "kong qi",
    "天空": "tian kong",
    "清零": "qing ling",
    "清空": "qing kong",
    "干脆": "gan cui",
    "难怪": "nan guai",
    "困难": "kun nan",
    "难受": "nan shou",
    "太难了": "tai nan le",
    "好难": "hao nan",
    "绿茶": "lv cha",
    "绿色": "lv se",
    "女生": "nv sheng",
    "女孩": "nv hai",
    "女儿": "nv er",
    "女友": "nv you",
    "旅游": "lv you",
    "律师": "lv shi",
    "效率": "xiao lv",
    "概率": "gai lv",
    "频率": "pin lv",
    "转化率": "zhuan hua lv",
    "留存率": "liu cun lv",
    "点击率": "dian ji lv",
    "丢包率": "diu bao lv",
    "分辨率": "fen bian lv",
    "刷新率": "shua xin lv",
    "准确率": "zhun que lv",
    "策略": "ce lve",
    "略过": "lve guo",
    "忽略": "hu lve",
    "露面": "lou mian",
    "暴露": "bao lu",
    "沐浴露": "mu yu lu",
    "倒霉": "dao mei",
    "倒计时": "dao ji shi",
    "倒车": "dao che",
    "背诵": "bei song",
    "背包": "bei bao",
    "背景": "bei jing",
    "备份": "bei fen",
    "备忘录": "bei wang lu",
    "尽量": "jin liang",
    "尽快": "jin kuai",
    "尽管": "jin guan",
    "尽早": "jin zao",
    "弹幕": "dan mu",
    "弹幕墙": "dan mu qiang",
    "弹窗": "tan chuang",
    "弹出": "tan chu",
    "反弹": "fan tan",
    "涨价": "zhang jia",
    "暴涨": "bao zhang",
    "头疼": "tou teng",
    "省电": "sheng dian",
    "省事": "sheng shi",
    "省钱": "sheng qian",
    "省心": "sheng xin",
    "肯定": "ken ding",
    "应该": "ying gai",
    "回复": "hui fu",
    "回应": "hui ying",
    "响应": "xiang ying",
    "应用": "ying yong",
    "应用程序": "ying yong cheng xu",
    "适应": "shi ying",
    "供应": "gong ying",
    "供应商": "gong ying shang",
    "答应": "da ying",
    "反应": "fan ying",
    "直接": "zhi jie",
    "一直": "yi zhi",
    "只有": "zhi you",
    "只是": "zhi shi",
    "只要": "zhi yao",
    "只能": "zhi neng",
    "只好": "zhi hao",
    "只剩": "zhi sheng",
    "一只": "yi zhi",
    "中餐": "zhong can",
    "中午": "zhong wu",
    "中间": "zhong jian",
    "中文": "zhong wen",
    "中心": "zhong xin",
    "中国": "zhong guo",
    "中奖": "zhong jiang",
    "中暑": "zhong shu",
    "物种": "wu zhong",
    "那种": "na zhong",
    "这种": "zhe zhong",
    "各种": "ge zhong",
    "一种": "yi zhong",
    "几种": "ji zhong",
    "转正": "zhuan zheng",
    "转发": "zhuan fa",
    "转账": "zhuan zhang",
    "转换": "zhuan huan",
    "转圈": "zhuan quan",
    "转圈圈": "zhuan quan quan",
    "转文字": "zhuan wen zi",
    "好转": "hao zhuan",
    "传给": "chuan gei",
    "上传": "shang chuan",
    "传输": "chuan shu",
    "传说": "chuan shuo",
    "宣传": "xuan chuan",
    "参会": "can hui",
    "参加": "can jia",
    "参考": "can kao",
    "参数": "can shu",
    "曾经": "ceng jing",
    "隐藏": "yin cang",
    "收藏": "shou cang",
    "收藏夹": "shou cang jia",
    "处境": "chu jing",
    "处理": "chu li",
    "安检处": "an jian chu",
    "好处": "hao chu",
    "到处": "dao chu",
    "相处": "xiang chu",
    "单身": "dan shen",
    "单独": "dan du",
    "菜单": "cai dan",
    "订单": "ding dan",
    "买单": "mai dan",
    "拼单": "pin dan",
    "凑单": "cou dan",
    "清单": "qing dan",
    "当然": "dang ran",
    "当时": "dang shi",
    "当前": "dang qian",
    "当天": "dang tian",
    "当面": "dang mian",
    "上当": "shang dang",
    "恰当": "qia dang",
    "相当": "xiang dang",
    "力度": "li du",
    "温度": "wen du",
    "进度": "jin du",
    "速度": "su du",
    "角度": "jiao du",
    "态度": "tai du",
    "饱和度": "bao he du",
    "活跃度": "huo yue du",
    "时间": "shi jian",
    "房间": "fang jian",
    "期间": "qi jian",
    "区间": "qu jian",
    "直播间": "zhi bo jian",
    "午间": "wu jian",
    "早间": "zao jian",
    "晚间": "wan jian",
    "间隔": "jian ge",
    "将来": "jiang lai",
    "降温": "jiang wen",
    "降价": "jiang jia",
    "降低": "jiang di",
    "下降": "xia jiang",
    "降级": "jiang ji",
    "教我": "jiao wo",
    "教程": "jiao cheng",
    "教育": "jiao yu",
    "教学": "jiao xue",
    "结果": "jie guo",
    "结束": "jie shu",
    "结婚": "jie hun",
    "结账": "jie zhang",
    "结构": "jie gou",
    "总结": "zong jie",
    "纠结": "jiu jie",
    "结实": "jie shi",
    "解决": "jie jue",
    "解释": "jie shi",
    "理解": "li jie",
    "解锁": "jie suo",
    "了解": "liao jie",
    "切入点": "qie ru dian",
    "切换": "qie huan",
    "截图": "jie tu",
    "截屏": "jie ping",
    "强调": "qiang diao",
    "强烈": "qiang lie",
    "增强": "zeng qiang",
    "勉强": "mian qiang",
    "倔强": "jue jiang",
    "散步": "san bu",
    "解散": "jie san",
    "分散": "fen san",
    "联系": "lian xi",
    "关系": "guan xi",
    "系统": "xi tong",
    "系列": "xi lie",
    "系数": "xi shu",
    "系鞋带": "ji xie dai",
    "相信": "xiang xin",
    "相同": "xiang tong",
    "相关": "xiang guan",
    "互相": "hu xiang",
    "相机": "xiang ji",
    "相册": "xiang ce",
    "真相": "zhen xiang",
    "长相": "zhang xiang",
    "兴奋": "xing fen",
    "高兴": "gao xing",
    "兴趣": "xing qu",
    "折腾": "zhe teng",
    "打折": "da zhe",
    "折叠": "zhe die",
    "折磨": "zhe mo",
    "工作": "gong zuo",
    "操作": "cao zuo",
    "合作": "he zuo",
    "作用": "zuo yong",
    "作业": "zuo ye",
    "作品": "zuo pin",
    "作息": "zuo xi",
    "写作": "xie zuo",
    "螺蛳粉": "luo si fen",
    "洗发水": "xi fa shui",
    "护发素": "hu fa su",
    "没关系": "mei guan xi",
    "不好意思": "bu hao yi si",
    "等一下": "deng yi xia",
    "等会儿": "deng hui er",
    "一会见": "yi hui jian",
    "一会儿": "yi hui er",
    "待会儿": "dai hui er",
    "好不好": "hao bu hao",
    "行不行": "xing bu xing",
    "对不对": "dui bu dui",
    "是不是": "shi bu shi",
    "能不能": "neng bu neng",
    "要不要": "yao bu yao",
    "会不会": "hui bu hui",
    "有没有": "you mei you",
    "去不去": "qu bu qu",
    "来不来": "lai bu lai",
    "买不买": "mai bu mai",
    "吃不吃": "chi bu chi",
    "看不看": "kan bu kan",
    "合着": "he zhe",
    "冲鸭": "chong ya",
    "绝绝子": "jue jue zi",
    "给力": "gei li",
    "发烫": "fa tang",
    "掉电": "diao dian",
    "充不进": "chong bu jin",
    "连不上": "lian bu shang",
    "断网": "duan wang",
    "屏保": "ping bao",
    "暗黑": "an hei",
    "缓存": "huan cun",
    "缓冲": "huan chong",
    "固件": "gu jian",
    "光猫": "guang mao",
    "网线": "wang xian",
    "散热": "san re",
    "水冷": "shui leng",
    "扩展坞": "kuo zhan wu",
    "保护壳": "bao hu ke",
    "钢化膜": "gang hua mo",
    "微单": "wei dan",
    "优盘": "you pan",
    "蓝牙": "lan ya",
    "隔空投": "ge kong tou",
    "隔空投送": "ge kong tou song",
    "朋友圈": "peng you quan",
    "公众号": "gong zhong hao",
    "小程序": "xiao cheng xu",
    "视频号": "shi pin hao",
    "热搜": "re sou",
    "扫码": "sao ma",
    "乘车码": "cheng che ma",
    "健康码": "jian kang ma",
    "取件码": "qu jian ma",
    "驿站": "yi zhan",
    "创可贴": "chuang ke tie",
    "退烧药": "tui shao yao",
    "感冒药": "gan mao yao",
    "洗洁精": "xi jie jing",
    "消毒液": "xiao du ye",
    "洗衣液": "xi yi ye",
    "柔顺剂": "rou shun ji",
    "防晒霜": "fang shai shuang",
    "润唇膏": "run chun gao",
    "护手霜": "hu shou shuang",
    "洗面奶": "xi mian nai",
    "湿纸巾": "shi zhi jin",
    "抽纸": "chou zhi",
    "遮阳伞": "zhe yang san",
    "充电宝": "chong dian bao",
    "网约车": "wang yue che",
    "顺风车": "shun feng che",
    "出租车": "chu zu che",
    "公交车": "gong jiao che",
    "高铁站": "gao tie zhan",
    "候机厅": "hou ji ting",
    "登机口": "deng ji kou",
    "麻辣烫": "ma la tang",
    "小龙虾": "xiao long xia",
    "酸菜鱼": "suan cai yu",
    "烤冷面": "kao leng mian",
    "牛肉面": "niu rou mian",
    "刀削面": "dao xiao mian",
    "三明治": "san ming zhi",
    "汉堡包": "han bao bao",
    "煎饼": "jian bing",
    "豆浆": "dou jiang",
    "油条": "you tiao",
    "粥铺": "zhou pu",
    "甜品": "tian pin",
    "烤肉": "kao rou",
    "炸鸡": "zha ji",
    "奶茶": "nai cha",
    "咖啡": "ka fei",
    "火锅": "huo guo",
    "烧烤": "shao kao",
    "猫砂盆": "mao sha pen",
    "猫粮": "mao liang",
    "狗粮": "gou liang",
    "健身房": "jian shen fang",
    "游泳馆": "you yong guan",
    "羽毛球": "yu mao qiu",
    "乒乓球": "ping pang qiu",
    "篮球场": "lan qiu chang",
    "植物园": "zhi wu yuan",
    "动物园": "dong wu yuan",
    "博物馆": "bo wu guan",
    "演唱会": "yan chang hui",
    "电影票": "dian ying piao",
    "物业费": "wu ye fei",
    "停车费": "ting che fei",
    "燃气费": "ran qi fei",
    "水电费": "shui dian fei",
    "宽带费": "kuan dai fei",
    "公积金": "gong ji jin",
    "身份证": "shen fen zheng",
    "驾驶证": "jia shi zheng",
    "二维码": "er wei ma",
    "收款码": "shou kuan ma",
    "付款码": "fu kuan ma",
    "优惠券": "you hui quan",
    "满减券": "man jian quan",
    "购物车": "gou wu che",
    "保修期": "bao xiu qi",
    "月嫂": "yue sao",
    "保洁": "bao jie",
    "修鞋": "xiu xie",
    "配钥匙": "pei yao shi",
    "钥匙": "yao shi",
    "开锁": "kai suo",
    "搬家": "ban jia",
    "加班": "jia ban",
    "复盘": "fu pan",
    "回滚": "hui gun",
    "排期": "pai qi",
    "评审": "ping shen",
    "汇报": "hui bao",
    "审批": "shen pi",
    "报销": "bao xiao",
    "晋升": "jin sheng",
    "绩效": "ji xiao",
    "考核": "kao he",
    "简历": "jian li",
    "薪资": "xin zi",
    "奖金": "jiang jin",
    "福利": "fu li",
    "甲方": "jia fang",
    "乙方": "yi fang",
    "研发": "yan fa",
    "运维": "yun wei",
    "法务": "fa wu",
    "行政": "xing zheng",
    "投影仪": "tou ying yi",
    "白板笔": "bai ban bi",
    "日程表": "ri cheng biao",
    "待办": "dai ban",
    "里程碑": "li cheng bei",
    "优先级": "you xian ji",
    "时间线": "shi jian xian",
    "交付物": "jiao fu wu",
    "验收": "yan shou",
    "碰头会": "peng tou hui",
    "站立会": "zhan li hui",
    "启动会": "qi dong hui",
    "工单": "gong dan",
    "灰度": "hui du",
    "监控": "jian kong",
    "报警": "bao jing",
    "值班": "zhi ban",
    "排班": "pai ban",
    "曝光": "pu guang",
    "痛点": "tong dian",
    "突破口": "tu po kou",
    "落地页": "luo di ye",
    "流程图": "liu cheng tu",
    "架构图": "jia gou tu",
    "原型图": "yuan xing tu",
    "设计稿": "she ji gao",
    "白皮书": "bai pi shu",
    "确认函": "que ren han",
    "邀请函": "yao qing han",
    "授权书": "shou quan shu",
    "试用期": "shi yong qi",
    "考察期": "kao cha qi",
    "窗口期": "chuang kou qi",
    "过渡期": "guo du qi",
    "瓶颈期": "ping jing qi",
    "攻坚期": "gong jian qi",
    "冲刺期": "chong ci qi",
    "收尾期": "shou wei qi",
    "归档": "gui dang",
    "驳回": "bo hui",
    "查收": "cha shou",
    "已发送": "yi fa song",
    "已通过": "yi tong guo",
    "待审核": "dai shen he",
    "需修改": "xu xiu gai",
    "和": "he",
    "的": "de",
    "了": "le",
    "地": "de",
    "得": "de",
    "着": "zhe",
    "过": "guo",
    "啊": "a",
    "吧": "ba",
    "呢": "ne",
    "吗": "ma",
    "嘛": "ma",
    "啦": "la",
    "呀": "ya",
    "哇": "wa",
    "哦": "o",
    "嗯": "en",
    "哈": "ha",
    "给": "gei",
    "把": "ba",
    "都": "dou",
    "还": "hai",
    "没": "mei",
    "要": "yao",
    "会": "hui",
    "长": "chang",
    "重": "zhong",
    "行": "xing",
    "好": "hao",
    "看": "kan",
    "差": "cha",
    "干": "gan",
    "发": "fa",
    "为": "wei",
    "数": "shu",
    "挑": "tiao",
    "卡": "ka",
    "少": "shao",
    "只": "zhi",
    "中": "zhong",
    "种": "zhong",
    "单": "dan",
    "当": "dang",
    "间": "jian",
    "将": "jiang",
    "降": "jiang",
    "教": "jiao",
    "结": "jie",
    "解": "jie",
    "空": "kong",
    "累": "lei",
    "量": "liang",
    "难": "nan",
    "切": "qie",
    "强": "qiang",
    "散": "san",
    "省": "sheng",
    "系": "xi",
    "相": "xiang",
    "应": "ying",
    "转": "zhuan",
    "传": "chuan",
    "倒": "dao",
    "背": "bei",
    "藏": "cang",
    "处": "chu",
    "度": "du",
    "假": "jia",
    "尽": "jin",
    "乐": "le",
    "露": "lu",
    "落": "luo",
    "折": "zhe",
    "作": "zuo",
    "女": "nv",
    "绿": "lv",
    "旅": "lv",
    "律": "lv",
    "率": "lv",
    "略": "lve",
}


class RimePinyinAnnotator:
    """Phrase-first Rime pinyin annotator validated against 8105/base/ext dicts."""

    def __init__(self, shared_support: Path) -> None:
        self.char_best: Dict[str, Tuple[int, str]] = {}
        self.char_valid: Dict[str, Set[str]] = {}
        self.word_best: Dict[str, Tuple[int, str]] = {}
        self.max_word_len = 8

        self._load_dict(shared_support / "8105.dict.yaml", is_char=True)
        self._load_dict(shared_support / "base.dict.yaml", is_char=False)
        self._load_dict(shared_support / "ext.dict.yaml", is_char=False)

    def _load_dict(self, path: Path, is_char: bool) -> None:
        in_body = False
        with path.open("r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                if not in_body:
                    if line.startswith("..."):
                        in_body = True
                    continue
                s = line.strip()
                if not s or s.startswith("#"):
                    continue
                parts = s.split("\t")
                if len(parts) < 2:
                    continue
                word = parts[0]
                py = " ".join(parts[1].strip().split())
                if not word or not py:
                    continue
                wt = 0
                if len(parts) >= 3:
                    try:
                        wt = int(parts[2].strip().rstrip("%"))
                    except ValueError:
                        wt = 0
                if len(word) == 1:
                    self.char_valid.setdefault(word, set()).add(py)
                    cur = self.char_best.get(word)
                    if cur is None or wt > cur[0]:
                        self.char_best[word] = (wt, py)
                elif not is_char and len(word) <= self.max_word_len:
                    syls = py.split()
                    if len(syls) == len(word):
                        cur = self.word_best.get(word)
                        if cur is None or wt > cur[0]:
                            self.word_best[word] = (wt, py)

    def annotate(self, text: str) -> str:
        """Return space-separated Rime pinyin for pure CJK text using overrides + longest match."""
        n = len(text)
        i = 0
        out: List[str] = []
        while i < n:
            if not is_cjk(text[i]):
                i += 1
                continue
            matched = False
            # 1. Explicit phrase overrides (longest first, length >= 2)
            for l in range(min(self.max_word_len, n - i), 1, -1):
                sub = text[i : i + l]
                if sub in PHRASE_PINYIN_OVERRIDES:
                    out.extend(PHRASE_PINYIN_OVERRIDES[sub].split())
                    i += l
                    matched = True
                    break
            if matched:
                continue
            # 2. Dictionary phrase match (length >= 2)
            for l in range(min(6, n - i), 1, -1):
                sub = text[i : i + l]
                if sub in self.word_best:
                    out.extend(self.word_best[sub][1].split())
                    i += l
                    matched = True
                    break
            if matched:
                continue
            # 3. Single char override or 8105 highest-weight reading
            ch = text[i]
            if ch in PHRASE_PINYIN_OVERRIDES:
                out.append(PHRASE_PINYIN_OVERRIDES[ch])
            elif ch in self.char_best:
                out.append(self.char_best[ch][1])
            else:
                raise ValueError(f"Character {ch!r} in {text!r} has no pinyin in 8105.dict.yaml")
            i += 1
        return " ".join(out)

    def validate(self, text: str, pinyin: str) -> None:
        cjk = [c for c in text if is_cjk(c)]
        syls = pinyin.split()
        if len(cjk) != len(syls):
            raise ValueError(f"Length mismatch: {text!r} ({len(cjk)}) vs {pinyin!r} ({len(syls)})")
        for ch, sy in zip(cjk, syls):
            valid = self.char_valid.get(ch, set())
            if valid and sy not in valid:
                # Allow common colloquial neutral/erhua or standard reading check
                raise ValueError(f"Invalid reading {sy!r} for char {ch!r} in {text!r} (valid={sorted(valid)})")


# ==============================================================================
# Group A: 200 Short-code High-Frequency Cases (1-2 keys)
# Each entry: (digits, target, pinyin, subtag)
# ==============================================================================

GROUP_A_ITEMS: List[Tuple[str, str, str, str]] = [
    # --- 1-key high-frequency single chars (24 cases across keys 2..9) ---
    ("2", "啊", "a", "1key"), ("2", "不", "bu", "1key"), ("2", "把", "ba", "1key"),
    ("3", "的", "de", "1key"), ("3", "对", "dui", "1key"), ("3", "都", "dou", "1key"),
    ("4", "好", "hao", "1key"), ("4", "很", "hen", "1key"), ("4", "个", "ge", "1key"),
    ("5", "了", "le", "1key"), ("5", "来", "lai", "1key"), ("5", "就", "jiu", "1key"),
    ("6", "没", "mei", "1key"), ("6", "那", "na", "1key"), ("6", "你", "ni", "1key"),
    ("7", "是", "shi", "1key"), ("7", "说", "shuo", "1key"), ("7", "人", "ren", "1key"),
    ("8", "他", "ta", "1key"), ("8", "她", "ta", "1key"), ("8", "太", "tai", "1key"),
    ("9", "我", "wo", "1key"), ("9", "有", "you", "1key"), ("9", "要", "yao", "1key"),

    # --- 2-key exact 2-letter high-freq single chars (96 cases) ---
    ("96", "我", "wo", "2key_exact"), ("96", "无", "wu", "2key_exact"), ("96", "握", "wo", "2key_exact"),
    ("96", "窝", "wo", "2key_exact"), ("96", "卧", "wo", "2key_exact"), ("96", "有", "you", "2key_prefix"),
    ("22", "吧", "ba", "2key_exact"), ("22", "把", "ba", "2key_exact"), ("22", "爸", "ba", "2key_exact"),
    ("22", "八", "ba", "2key_exact"), ("22", "擦", "ca", "2key_exact"), ("22", "拔", "ba", "2key_exact"),
    ("33", "的", "de", "2key_exact"), ("33", "得", "de", "2key_exact"), ("33", "地", "de", "2key_exact"),
    ("33", "德", "de", "2key_exact"), ("33", "诶", "ei", "2key_exact"), ("33", "费", "fei", "2key_prefix"),
    ("53", "了", "le", "2key_exact"), ("53", "可", "ke", "2key_exact"), ("53", "乐", "le", "2key_exact"),
    ("53", "课", "ke", "2key_exact"), ("53", "客", "ke", "2key_exact"), ("53", "科", "ke", "2key_exact"),
    ("53", "刻", "ke", "2key_exact"), ("53", "颗", "ke", "2key_exact"), ("53", "渴", "ke", "2key_exact"),
    ("64", "你", "ni", "2key_exact"), ("64", "米", "mi", "2key_exact"), ("64", "密", "mi", "2key_exact"),
    ("64", "迷", "mi", "2key_exact"), ("64", "秘", "mi", "2key_exact"), ("64", "泥", "ni", "2key_exact"),
    ("64", "拟", "ni", "2key_exact"), ("64", "逆", "ni", "2key_exact"), ("64", "哦", "o", "1key_alt"),
    ("74", "起", "qi", "2key_exact"), ("74", "气", "qi", "2key_exact"), ("74", "期", "qi", "2key_exact"),
    ("74", "其", "qi", "2key_exact"), ("74", "七", "qi", "2key_exact"), ("74", "奇", "qi", "2key_exact"),
    ("74", "四", "si", "2key_exact"), ("74", "思", "si", "2key_exact"), ("74", "死", "si", "2key_exact"),
    ("74", "私", "si", "2key_exact"), ("74", "日", "ri", "2key_exact"), ("74", "皮", "pi", "2key_exact"),
    ("74", "批", "pi", "2key_exact"), ("74", "企", "qi", "2key_exact"), ("74", "器", "qi", "2key_exact"),
    ("82", "他", "ta", "2key_exact"), ("82", "她", "ta", "2key_exact"), ("82", "它", "ta", "2key_exact"),
    ("82", "塔", "ta", "2key_exact"), ("82", "踏", "ta", "2key_exact"), ("82", "塌", "ta", "2key_exact"),
    ("94", "一", "yi", "2key_exact"), ("94", "以", "yi", "2key_exact"), ("94", "已", "yi", "2key_exact"),
    ("94", "意", "yi", "2key_exact"), ("94", "义", "yi", "2key_exact"), ("94", "衣", "yi", "2key_exact"),
    ("94", "医", "yi", "2key_exact"), ("94", "系", "xi", "2key_exact"), ("94", "西", "xi", "2key_exact"),
    ("94", "喜", "xi", "2key_exact"), ("94", "洗", "xi", "2key_exact"), ("94", "细", "xi", "2key_exact"),
    ("94", "习", "xi", "2key_exact"), ("94", "息", "xi", "2key_exact"), ("94", "自", "zi", "2key_exact"),
    ("94", "字", "zi", "2key_exact"), ("94", "子", "zi", "2key_exact"), ("94", "资", "zi", "2key_exact"),
    ("43", "个", "ge", "2key_exact"), ("43", "和", "he", "2key_exact"), ("43", "合", "he", "2key_exact"),
    ("43", "喝", "he", "2key_exact"), ("43", "河", "he", "2key_exact"), ("43", "何", "he", "2key_exact"),
    ("43", "哥", "ge", "2key_exact"), ("43", "歌", "ge", "2key_exact"), ("43", "格", "ge", "2key_exact"),
    ("43", "各", "ge", "2key_exact"), ("43", "盒", "he", "2key_exact"), ("43", "核", "he", "2key_exact"),
    ("28", "不", "bu", "2key_exact"), ("28", "部", "bu", "2key_exact"), ("28", "步", "bu", "2key_exact"),
    ("28", "布", "bu", "2key_exact"), ("28", "补", "bu", "2key_exact"), ("28", "粗", "cu", "2key_exact"),
    ("28", "促", "cu", "2key_exact"), ("28", "醋", "cu", "2key_exact"), ("28", "捕", "bu", "2key_exact"),
    ("62", "那", "na", "2key_exact"), ("62", "哪", "na", "2key_exact"), ("62", "拿", "na", "2key_exact"),
    ("62", "吗", "ma", "2key_exact"), ("62", "妈", "ma", "2key_exact"), ("62", "马", "ma", "2key_exact"),
    ("62", "码", "ma", "2key_exact"), ("62", "嘛", "ma", "2key_exact"), ("62", "麻", "ma", "2key_exact"),
    ("32", "大", "da", "2key_exact"), ("32", "打", "da", "2key_exact"), ("32", "达", "da", "2key_exact"),
    ("32", "答", "da", "2key_exact"), ("32", "发", "fa", "2key_exact"), ("32", "法", "fa", "2key_exact"),
    ("32", "罚", "fa", "2key_exact"), ("32", "搭", "da", "2key_exact"), ("32", "乏", "fa", "2key_exact"),
    ("54", "里", "li", "2key_exact"), ("54", "理", "li", "2key_exact"), ("54", "力", "li", "2key_exact"),
    ("54", "立", "li", "2key_exact"), ("54", "利", "li", "2key_exact"), ("54", "离", "li", "2key_exact"),
    ("54", "机", "ji", "2key_exact"), ("54", "几", "ji", "2key_exact"), ("54", "己", "ji", "2key_exact"),
    ("54", "记", "ji", "2key_exact"), ("54", "级", "ji", "2key_exact"), ("54", "极", "ji", "2key_exact"),
    ("54", "急", "ji", "2key_exact"), ("54", "集", "ji", "2key_exact"), ("54", "基", "ji", "2key_exact"),
    ("54", "季", "ji", "2key_exact"), ("54", "技", "ji", "2key_exact"), ("54", "既", "ji", "2key_exact"),
    ("54", "寄", "ji", "2key_exact"), ("54", "际", "ji", "2key_exact"), ("54", "例", "li", "2key_exact"),
    ("34", "第", "di", "2key_exact"), ("34", "地", "di", "2key_exact"), ("34", "低", "di", "2key_exact"),
    ("34", "底", "di", "2key_exact"), ("34", "弟", "di", "2key_exact"), ("34", "帝", "di", "2key_exact"),
    ("24", "比", "bi", "2key_exact"), ("24", "必", "bi", "2key_exact"), ("24", "笔", "bi", "2key_exact"),
    ("24", "闭", "bi", "2key_exact"), ("24", "币", "bi", "2key_exact"), ("24", "次", "ci", "2key_exact"),
    ("24", "词", "ci", "2key_exact"), ("24", "此", "ci", "2key_exact"), ("24", "爱", "ai", "2key_exact"),
    ("26", "安", "an", "2key_exact"), ("26", "按", "an", "2key_exact"), ("26", "案", "an", "2key_exact"),
    ("26", "暗", "an", "2key_exact"), ("26", "波", "bo", "2key_exact"), ("26", "播", "bo", "2key_exact"),
    ("26", "博", "bo", "2key_exact"), ("26", "伯", "bo", "2key_exact"), ("26", "薄", "bo", "2key_exact"),
    ("38", "度", "du", "2key_exact"), ("38", "都", "du", "2key_exact"), ("38", "读", "du", "2key_exact"),
    ("38", "独", "du", "2key_exact"), ("38", "服", "fu", "2key_exact"), ("38", "付", "fu", "2key_exact"),
    ("38", "复", "fu", "2key_exact"), ("38", "负", "fu", "2key_exact"), ("38", "副", "fu", "2key_exact"),
    ("58", "去", "qu", "2key_exact"), ("58", "路", "lu", "2key_exact"), ("58", "录", "lu", "2key_exact"),
    ("58", "陆", "lu", "2key_exact"), ("58", "局", "ju", "2key_exact"), ("58", "句", "ju", "2key_exact"),
    ("58", "具", "ju", "2key_exact"), ("58", "据", "ju", "2key_exact"), ("58", "举", "ju", "2key_exact"),
    ("58", "剧", "ju", "2key_exact"), ("58", "苦", "ku", "2key_exact"), ("58", "库", "ku", "2key_exact"),
    ("58", "酷", "ku", "2key_exact"), ("58", "旅", "lv", "2key_exact"), ("58", "绿", "lv", "2key_exact"),
    ("68", "目", "mu", "2key_exact"), ("68", "木", "mu", "2key_exact"), ("68", "母", "mu", "2key_exact"),
    ("68", "幕", "mu", "2key_exact"), ("68", "努", "nu", "2key_exact"), ("68", "女", "nv", "2key_exact"),
    ("68", "怒", "nu", "2key_exact"), ("68", "偶", "ou", "2key_exact"), ("68", "欧", "ou", "2key_exact"),
    ("78", "去", "qu", "2key_exact"), ("78", "区", "qu", "2key_exact"), ("78", "取", "qu", "2key_exact"),
    ("78", "趣", "qu", "2key_exact"), ("78", "曲", "qu", "2key_exact"), ("78", "如", "ru", "2key_exact"),
    ("78", "入", "ru", "2key_exact"), ("78", "速", "su", "2key_exact"), ("78", "诉", "su", "2key_exact"),
    ("78", "素", "su", "2key_exact"), ("78", "宿", "su", "2key_exact"), ("78", "普", "pu", "2key_exact"),
    ("84", "提", "ti", "2key_exact"), ("84", "体", "ti", "2key_exact"), ("84", "题", "ti", "2key_exact"),
    ("84", "替", "ti", "2key_exact"), ("84", "踢", "ti", "2key_exact"), ("84", "梯", "ti", "2key_exact"),
    ("88", "图", "tu", "2key_exact"), ("88", "土", "tu", "2key_exact"), ("88", "突", "tu", "2key_exact"),
    ("88", "途", "tu", "2key_exact"), ("88", "吐", "tu", "2key_exact"), ("88", "兔", "tu", "2key_exact"),
    ("98", "无", "wu", "2key_exact"), ("98", "五", "wu", "2key_exact"), ("98", "物", "wu", "2key_exact"),
    ("98", "务", "wu", "2key_exact"), ("98", "午", "wu", "2key_exact"), ("98", "误", "wu", "2key_exact"),
    ("98", "需", "xu", "2key_exact"), ("98", "许", "xu", "2key_exact"), ("98", "续", "xu", "2key_exact"),
    ("98", "序", "xu", "2key_exact"), ("98", "于", "yu", "2key_exact"), ("98", "与", "yu", "2key_exact"),
    ("98", "语", "yu", "2key_exact"), ("98", "雨", "yu", "2key_exact"), ("98", "鱼", "yu", "2key_exact"),
    ("98", "组", "zu", "2key_exact"), ("98", "足", "zu", "2key_exact"), ("98", "租", "zu", "2key_exact"),
    ("93", "也", "ye", "2key_exact"), ("93", "业", "ye", "2key_exact"), ("93", "夜", "ye", "2key_exact"),
    ("93", "页", "ye", "2key_exact"), ("93", "爷", "ye", "2key_exact"), ("93", "则", "ze", "2key_exact"),
    ("93", "责", "ze", "2key_exact"), ("93", "择", "ze", "2key_exact"), ("93", "泽", "ze", "2key_exact"),
    ("92", "呀", "ya", "2key_exact"), ("92", "压", "ya", "2key_exact"), ("92", "牙", "ya", "2key_exact"),
    ("92", "亚", "ya", "2key_exact"), ("92", "哇", "wa", "2key_exact"), ("92", "挖", "wa", "2key_exact"),
    ("92", "瓦", "wa", "2key_exact"), ("92", "杂", "za", "2key_exact"), ("92", "咱", "zan", "2key_prefix"),

    # --- 2-key high-frequency 2-char jianpin / abbreviations (80 cases) ---
    ("96", "我们", "wo men", "2key_jp"), ("96", "我要", "wo yao", "2key_jp"), ("96", "网上", "wang shang", "2key_jp"),
    ("96", "问题", "wen ti", "2key_jp"), ("96", "为什么", "wei shen me", "2key_jp"), ("96", "完美", "wan mei", "2key_jp"),
    ("22", "不错", "bu cuo", "2key_jp"), ("22", "爸爸", "ba ba", "2key_jp"), ("22", "办法", "ban fa", "2key_jp"),
    ("22", "帮忙", "bang mang", "2key_jp"), ("22", "宝宝", "bao bao", "2key_jp"), ("22", "本来", "ben lai", "2key_jp"),
    ("33", "等等", "deng deng", "2key_jp"), ("33", "东西", "dong xi", "2key_jp"), ("33", "地方", "di fang", "2key_jp"),
    ("33", "大家", "da jia", "2key_jp"), ("33", "当然", "dang ran", "2key_jp"), ("33", "到底", "dao di", "2key_jp"),
    ("53", "可以", "ke yi", "2key_jp"), ("53", "看到", "kan dao", "2key_jp"), ("53", "可能", "ke neng", "2key_jp"),
    ("53", "开始", "kai shi", "2key_jp"), ("53", "快点", "kuai dian", "2key_jp"), ("53", "觉得", "jue de", "2key_jp"),
    ("74", "什么", "shen me", "2key_jp"), ("74", "时候", "shi hou", "2key_jp"), ("74", "手机", "shou ji", "2key_jp"),
    ("74", "时间", "shi jian", "2key_jp"), ("74", "事情", "shi qing", "2key_jp"), ("74", "确实", "que shi", "2key_jp"),
    ("74", "其实", "qi shi", "2key_jp"), ("74", "其他", "qi ta", "2key_jp"), ("74", "请问", "qing wen", "2key_jp"),
    ("64", "你好", "ni hao", "2key_jp"), ("64", "明天", "ming tian", "2key_jp"), ("64", "目前", "mu qian", "2key_jp"),
    ("64", "那个", "na ge", "2key_jp"), ("64", "哪里", "na li", "2key_jp"), ("64", "每个", "mei ge", "2key_jp"),
    ("42", "好的", "hao de", "2key_jp"), ("42", "还是", "hai shi", "2key_jp"), ("42", "还有", "hai you", "2key_jp"),
    ("42", "哈哈", "ha ha", "2key_jp"), ("42", "感觉", "gan jue", "2key_jp"), ("42", "刚才", "gang cai", "2key_jp"),
    ("42", "工作", "gong zuo", "2key_jp"), ("42", "公司", "gong si", "2key_jp"), ("42", "关系", "guan xi", "2key_jp"),
    ("94", "知道", "zhi dao", "2key_jp"), ("94", "怎么", "zen me", "2key_jp"), ("94", "自己", "zi ji", "2key_jp"),
    ("94", "准备", "zhun bei", "2key_jp"), ("94", "注意", "zhu yi", "2key_jp"), ("94", "重要", "zhong yao", "2key_jp"),
    ("94", "直接", "zhi jie", "2key_jp"), ("94", "现在", "xian zai", "2key_jp"), ("94", "需要", "xu yao", "2key_jp"),
    ("94", "喜欢", "xi huan", "2key_jp"), ("94", "应该", "ying gai", "2key_jp"), ("94", "一样", "yi yang", "2key_jp"),
    ("94", "已经", "yi jing", "2key_jp"), ("94", "一直", "yi zhi", "2key_jp"), ("94", "意思", "yi si", "2key_jp"),
    ("82", "他们", "ta men", "2key_jp"), ("82", "天气", "tian qi", "2key_jp"), ("82", "特别", "te bie", "2key_jp"),
    ("82", "听说", "ting shuo", "2key_jp"), ("82", "同意", "tong yi", "2key_jp"), ("82", "通过", "tong guo", "2key_jp"),
    ("36", "电脑", "dian nao", "2key_jp"), ("36", "电话", "dian hua", "2key_jp"), ("36", "对方", "dui fang", "2key_jp"),
    ("36", "方便", "fang bian", "2key_jp"), ("36", "非常", "fei chang", "2key_jp"), ("36", "发现", "fa xian", "2key_jp"),
    ("63", "没有", "mei you", "2key_jp"), ("63", "没事", "mei shi", "2key_jp"), ("63", "明白", "ming bai", "2key_jp"),
    ("63", "麻烦", "ma fan", "2key_jp"), ("63", "努力", "nu li", "2key_jp"), ("63", "能力", "neng li", "2key_jp"),
    ("28", "不是", "bu shi", "2key_jp"), ("28", "不用", "bu yong", "2key_jp"), ("28", "不能", "bu neng", "2key_jp"),
    ("28", "不要", "bu yao", "2key_jp"), ("28", "出来", "chu lai", "2key_jp"), ("28", "处理", "chu li", "2key_jp"),
    ("54", "就是", "jiu shi", "2key_jp"), ("54", "今天", "jin tian", "2key_jp"), ("54", "结果", "jie guo", "2key_jp"),
    ("54", "解决", "jie jue", "2key_jp"), ("54", "计划", "ji hua", "2key_jp"), ("54", "继续", "ji xu", "2key_jp"),
    ("54", "开心", "kai xin", "2key_jp"), ("54", "联系", "lian xi", "2key_jp"), ("54", "理解", "li jie", "2key_jp"),
    ("43", "很好", "hen hao", "2key_jp"), ("43", "很多", "hen duo", "2key_jp"), ("43", "合适", "he shi", "2key_jp"),
    ("43", "好像", "hao xiang", "2key_jp"), ("43", "个人", "ge ren", "2key_jp"), ("43", "更新", "geng xin", "2key_jp"),
]


# ==============================================================================
# Group B: 500 Everyday 2-3 Char Words (4 balanced domains × 125)
# ==============================================================================

GROUP_B_COLLOQUIAL: List[str] = [
    "好的", "没事", "谢谢", "差不多", "无所谓", "真的吗", "可以啊", "没问题", "算了吧", "怎么了",
    "为什么", "太好了", "有点累", "等一下", "马上来", "知道了", "说实话", "说不定", "搞定了", "挺好的",
    "还可以", "太难了", "不一定", "先这样", "回头见", "慢点走", "别客气", "对不起", "没关系", "拜托了",
    "太棒了", "确实啊", "挺不错", "有点忙", "等会儿", "一会见", "刚醒呢", "刚到家", "快到了", "在路上",
    "别担心", "放心吧", "听你的", "随便吧", "都行啊", "看情况", "想多了", "开玩笑", "别介意", "辛苦了",
    "麻烦你", "不好说", "说真的", "老实说", "其实吧", "大概吧", "应该吧", "可能吧", "肯定行", "难怪呢",
    "怪不得", "挺开心", "不高兴", "好无聊", "好困啊", "好饿啊", "渴死了", "热死了", "冷死了", "累死了",
    "笑死了", "气死了", "急死了", "吓死了", "烦死了", "太慢了", "太快了", "太贵了", "太便宜", "不划算",
    "挺值的", "真香啊", "绝绝子", "挺实用", "很方便", "不麻烦", "太客气", "别见外", "常联系", "保重啊",
    "晚安啦", "早安啊", "拜拜啦", "再见啦", "加油啊", "稳住了", "别慌张", "冷静点", "慢慢来", "不着急",
    "挺离谱", "真无语", "太夸张", "没道理", "有道理", "挺合理", "不太行", "还凑合", "马马虎", "一般般",
    "还可以", "挺厉害", "真厉害", "太强了", "服气了", "羡慕了", "太惨了", "好可惜", "没办法", "尽力了",
    "别纠结", "想开点", "无所谓", "都一样", "差不多", "挺奇怪", "真奇怪", "搞不懂", "弄不清", "猜不到",
    "没想到", "居然是", "竟然会", "好家伙", "天哪呀", "救命啊", "太巧了", "真有缘", "太顺了", "真省心",
]

GROUP_B_WORKPLACE: List[str] = [
    "开会", "汇报", "方案", "进度", "评审", "需求", "排期", "上线", "回滚", "复盘",
    "对齐", "同步", "周报", "月报", "日报", "加班", "请假", "调休", "年假", "出差",
    "报销", "审批", "合同", "发票", "预算", "成本", "利润", "指标", "考核", "绩效",
    "晋升", "转正", "入职", "离职", "面试", "简历", "薪资", "奖金", "福利", "同事",
    "领导", "老板", "客户", "甲方", "乙方", "供应商", "合作方", "项目组", "产品线", "研发部",
    "测试部", "运维部", "设计部", "市场部", "销售部", "财务部", "法务部", "人事部", "行政部", "会议室",
    "投影仪", "白板笔", "日程表", "备忘录", "待办项", "里程碑", "优先级", "时间线", "交付物", "验收单",
    "反馈会", "碰头会", "站立会", "总结会", "启动会", "需求池", "任务单", "工单号", "版本号", "发布日",
    "灰度期", "监控台", "报警群", "值班表", "排班表", "工作量", "饱和度", "转化率", "留存率", "活跃度",
    "点击率", "曝光量", "增长点", "痛点词", "核心点", "突破口", "切入点", "落地页", "流程图", "架构图",
    "原型图", "设计稿", "需求书", "说明书", "白皮书", "计划书", "建议书", "通知单", "确认函", "邀请函",
    "授权书", "试用期", "考察期", "窗口期", "过渡期", "瓶颈期", "攻坚期", "冲刺期", "收尾期", "已通过",
    "待审核", "已驳回", "需修改", "请查收", "已发送", "负责人", "对接人", "执行力", "满意度", "可行性",
]

GROUP_B_DAILY_LIFE: List[str] = [
    "外卖", "奶茶", "咖啡", "火锅", "烧烤", "麻辣烫", "螺蛳粉", "汉堡包", "三明治", "酸菜鱼",
    "小龙虾", "烤冷面", "牛肉面", "刀削面", "米线店", "甜品店", "面包房", "水果店", "便利店", "大超市",
    "菜市场", "夜市街", "地铁站", "公交车", "出租车", "网约车", "顺风车", "高铁站", "火车站", "飞机场",
    "候机厅", "登机口", "安检处", "行李箱", "充电宝", "遮阳伞", "防晒霜", "洗发水", "沐浴露", "洗面奶",
    "护手霜", "润唇膏", "湿纸巾", "垃圾袋", "洗衣液", "柔顺剂", "洗洁精", "消毒液", "创可贴", "退烧药",
    "感冒药", "维生素", "体温计", "血压计", "快递柜", "取件码", "寄快递", "退换货", "购物车", "优惠券",
    "满减券", "秒杀价", "开发票", "保修期", "水电费", "燃气费", "物业费", "停车费", "宽带费", "流量包",
    "公积金", "社保卡", "医保卡", "身份证", "驾驶证", "行驶证", "银行卡", "信用卡", "借记卡", "二维码",
    "收款码", "付款码", "健康码", "乘车码", "电影票", "演唱会", "博物馆", "植物园", "动物园", "游乐场",
    "健身房", "游泳馆", "羽毛球", "乒乓球", "篮球场", "理发店", "洗衣店", "干洗店", "配钥匙", "开锁匠",
    "搬家车", "保洁员", "宠物店", "猫砂盆", "绿茶杯", "冰美式", "拿铁杯", "生椰拿", "早餐店", "夜宵摊",
    "步行街", "商业街", "停车场", "加油站", "充电桩", "服务区", "收费站", "检票口", "出站口", "进站口",
    "药店里", "医院挂", "体检单", "挂号费", "门诊部", "急诊科", "牙科诊", "眼镜店", "花店里", "书店里",
    "图书馆", "咖啡馆", "茶艺馆", "民宿房", "大床房", "双床房", "退房单", "早餐券", "登机牌", "托运箱",
]

GROUP_B_DIGITAL_TECH: List[str] = [
    "手机", "电脑", "平板", "耳机", "手表", "音箱", "键盘", "鼠标", "显示器", "充电器",
    "数据线", "扩展坞", "路由器", "交换机", "内存条", "固态盘", "机械盘", "散热器", "摄像头", "麦克风",
    "手写笔", "保护壳", "钢化膜", "自拍杆", "三脚架", "稳定器", "无人机", "存储卡", "读卡器", "移动盘",
    "无线网", "静音键", "音量键", "电源键", "指纹锁", "人脸锁", "截屏键", "云同步", "云备份", "压缩包",
    "安装包", "重装下", "重启下", "关机了", "开机慢", "死机了", "卡顿了", "闪退了", "黑屏了", "花屏了",
    "发烫了", "掉电快", "充不进", "连不上", "断网了", "延迟高", "丢包率", "带宽低", "网速慢", "下载慢",
    "上传快", "刷新下", "加载中", "缓冲慢", "转圈圈", "小程序", "公众号", "朋友圈", "视频号", "直播间",
    "弹幕墙", "评论区", "点赞数", "转发量", "收藏夹", "书签栏", "输入框", "候选栏", "九宫格", "全键盘",
    "手写板", "剪贴板", "粘贴板", "快捷键", "回车键", "退格键", "空格键", "换行符", "表情包", "颜文字",
    "免打扰", "通知栏", "状态栏", "小组件", "锁屏页", "主屏幕", "应用库", "设置页", "分辨率", "刷新率",
    "准确率", "服务器", "数据库", "防火墙", "局域网", "客户端", "服务端", "浏览器", "编辑器", "编译器",
    "解释器", "虚拟机", "模拟器", "调试器", "控制台", "命令行", "终端机", "脚本库", "依赖包", "配置文件",
    "安装包", "补丁包", "测试版", "正式版", "内测版", "公测版", "离线包", "热更新", "冷启动", "热启动",
    "内存泄", "高并发", "低延迟", "吞吐量", "压缩率", "命中率", "召回率", "蓝牙连", "信号差", "续航长",
]


# ==============================================================================
# Group C: 600 Everyday Short-to-Medium Sentences (4-8 CJK chars)
# ==============================================================================

GROUP_C_SENTENCES: List[str] = [
    # Greetings & daily check-ins (60)
    "今天晚上吃什么", "帮我看看这个", "我先去忙了", "有点卡顿啊", "早上好呀大家",
    "你那边天气怎么样", "今天过得怎么样", "吃过午饭了吗", "晚上有空出来吗", "明天几点起床",
    "你现在在哪里呀", "刚忙完手头的事", "睡得还好吗昨晚", "今天怎么这么冷", "外面下大雨了吗",
    "记得多穿点衣服", "出门别忘了带伞", "路上注意安全哦", "到了给我发消息", "我已经到家啦",
    "刚才没看到手机", "不好意思回晚了", "刚刚在开会呢", "现在方便说话吗", "有时间给我回电",
    "明天再接着聊吧", "早点休息别熬夜", "晚安做个好梦", "周末有什么安排", "好久没见面了呀",
    "最近工作忙不忙", "身体恢复得怎样", "注意休息别太累", "多喝热水照顾好", "祝你旅途愉快啊",
    "新年快乐万事顺", "生日快乐天天乐", "恭喜你顺利通过", "太为你感到高兴", "真的非常感谢你",
    "下次一定请你吃", "客气啥都是朋友", "有事随时找我哦", "别客气举手之劳", "你先忙不用管我",
    "等你有空再看吧", "不着急慢慢来就行", "大概什么时候能到", "我提前五分钟到", "你在门口等我吧",
    "马上下来别着急", "电梯有点慢等等", "我在楼下等你呢", "你穿什么颜色衣服", "看到你了在这边",
    "刚才信号不太好", "电话好像断线了", "重新给你打过去", "微信语音有点卡", "打字说吧更清楚",

    # Food, drinks & takeout (60)
    "中午点个外卖吧", "你想吃辣还是甜", "这家奶茶挺好喝", "少冰三分糖谢谢", "帮我带杯冰美式",
    "今晚去吃火锅吗", "楼下新开了烧烤", "这家面条真筋道", "米饭多加一点吧", "不要香菜不要葱",
    "外卖怎么还没到", "骑手已经在路上了", "刚下单预计半小时", "凑单差十块钱呢", "这个满减挺划算",
    "昨晚吃得太撑了", "今天想吃清淡点", "冰箱里还有水果", "买点苹果和香蕉", "西瓜切一半冰着",
    "酸菜鱼味道真不错", "小龙虾蒜蓉的好吃", "螺蛳粉加个炸蛋", "烤冷面加肠加蛋", "牛肉面多放点醋",
    "早餐吃的豆浆油条", "中午随便吃点就行", "晚上回家自己做饭", "想喝点热乎的粥", "这家咖啡太苦了",
    "甜品不要太甜腻", "面包刚出炉很香", "排了半小时终于买", "人太多换一家吧", "提前取个号排队",
    "我们四个人要包间", "菜单发我看一下", "先点这几个菜吧", "不够吃待会再加", "服务员麻烦加点水",
    "老板结账扫码付款", "发票开公司抬头", "大家平摊算账吧", "今天这顿我请客", "下次换我来买单",
    "饿得前胸贴后背", "嘴馋想吃炸鸡块", "夜宵点点烧烤串", "减肥期间少吃甜", "明天开始戒奶茶",
    "喝完咖啡睡不着觉", "绿茶泡浓了有点涩", "冰可乐加柠檬真爽", "汤太烫慢点喝哦", "这个菜稍微有点咸",
    "味道比上次淡了点", "分量给得还挺足", "包装严实没有洒漏", "给个五星好评吧", "下次还会再来光顾",

    # Work, meetings & collaboration (80)
    "十点准时开周会", "方案发你邮箱了", "麻烦帮我看下文档", "这个需求排期多久", "下周三能上线吗",
    "测试环境已经部署", "先发灰度观察一下", "线上报警怎么回事", "日志发群里看看", "马上回滚上一个版",
    "问题已经定位到了", "十分钟内修复上线", "今天复盘会几点开", "把会议纪要发一下", "几个结论再对齐下",
    "进度同步给大家看", "周报下班前记得交", "今晚可能要加会班", "明天想请半天年假", "下周二去上海出差",
    "报销单已经提交了", "麻烦领导审批一下", "合同法务正在审核", "发票已经寄给财务", "这个季度预算够吗",
    "核心指标涨了多少", "转化率比上周高点", "留存数据明天导出", "帮我拉一下明细表", "这个图配色不错呀",
    "设计稿还要微调下", "原型图我已经更新", "评审意见整理好了", "优先级最高的是啥", "先做核心主流程吧",
    "边缘情况后面再补", "工作量评估差不多", "资源紧张协调一下", "产品经理在会议室", "客户临时改了需求",
    "甲方要求周五交付", "供应商报价发来了", "合作方案再谈一轮", "新同事今天刚入职", "下午安排两场面试",
    "简历看起来还不错", "绩效面谈约在明天", "年终奖下个月发吧", "这个月调休用完了", "会议室被别人占了",
    "投影仪线接触不良", "共享屏幕能看到吗", "声音听得清楚吗", "你麦克风好像静音", "网络延迟稍微有点",
    "先切到文字沟通吧", "工单号发我查一下", "权限申请已经通过", "账号密码重置好了", "文档链接打不开呀",
    "重新授权一下试试", "这个版本变化挺大", "上线清单逐项核对", "监控面板目前正常", "值班表排到下月底",
    "周末谁负责值班呢", "有问题直接打电话", "今天效率挺高的呀", "总算把这活干完了", "明天继续推进二期",
    "辛苦大家配合支持", "感谢测试同学把关", "这块代码写得很清", "注释再补充详细点", "合并请求已经提了",
    "麻烦抽空评审代码", "流水线全部绿灯了", "打包脚本跑通了吗", "回归用例全部通过", "可以准备发正式版",

    # Tech, phone, keyboard & apps (80)
    "新手机用着顺手吗", "这个输入法挺好用", "九宫格打字真顺滑", "候选词排序准多了", "怎么突然有点卡顿",
    "内存占用降下来了", "重启一下试试看吧", "系统更新完更流畅", "电池掉电怎么快", "充了一小时才一半",
    "数据线好像接触差", "充电宝记得充满电", "无线网又连不上了", "路由器重启一下吧", "热点开一下借我连",
    "蓝牙耳机连不上", "左右耳音量不一样", "降噪模式效果不错", "键盘手感挺舒服的", "鼠标左键有点双击",
    "显示器亮度调低点", "护眼模式开着舒服", "分辨率调成最高吧", "刷新率高确实顺滑", "硬盘空间快不够用",
    "清理一下缓存文件", "照片全都备份云端", "微信占了好多空间", "聊天记录迁移好了", "安装包下载太慢了",
    "软件闪退了好几次", "黑屏之后自己重启", "手机背后有点发烫", "游戏帧率稳不住了", "把后台应用清一清",
    "验证码怎么收不到", "密码输错三次锁了", "人脸识别光线太暗", "指纹解锁湿手不灵", "截屏快捷键是哪个",
    "录屏声音没录进去", "隔空投送搜不到你", "文件太大传不过去", "打包压缩再发我吧", "网盘链接过期了呀",
    "重新分享个提取码", "浏览器开了太多页", "收藏夹整理一下吧", "输入框里拼音没清", "点重输应该全清掉",
    "退格键删字挺灵敏", "空格直接上屏首选", "长句整句命中真爽", "选完前段继续打尾", "左栏锁音节很方便",
    "语音转写准确率高", "剪贴板同步太实用", "手机复制电脑粘贴", "局域网同步零延迟", "暗黑模式晚上不刺",
    "字体大小调大一号", "皮肤配色很耐看呀", "通知栏消息太多了", "免打扰模式开起来", "小组件放桌面方便",
    "二维码扫不出来啊", "屏幕太暗调亮一点", "小程序加载转圈圈", "公众号文章转发你", "朋友圈发了几张图",
    "视频号直播卡住了", "弹幕太密挡住画面", "评论区都在夸这个", "点赞收藏防找不到", "历史记录里翻一下",
    "安装包体积瘦身了", "冷启动速度变快了", "离线也能正常使用", "不用联网更省流量", "隐私保护做得不错",

    # Commute, travel & weather (70)
    "地铁早高峰太挤了", "公交车还有两站到", "打车排队要等十分", "高峰期路上太堵了", "高架桥上一点不动",
    "换条小路绕过去吧", "导航显示还要半钟", "停车场没空位了呀", "新能源车充电排队", "高铁票抢到没有呀",
    "候补票终于兑现了", "提前一小时到车站", "刷身份证直接进站", "检票口在二楼东侧", "列车晚点十五分钟",
    "飞机因为天气延误", "登机口临时换号了", "行李箱超重得托运", "过安检把电脑拿出", "充电宝不能办托运",
    "酒店离地铁站很近", "前台说可以延迟退", "房间隔音效果一般", "楼下风景还挺好看", "明天去博物馆逛逛",
    "门票要提前网上约", "动物园周末人超多", "植物园花开得正好", "海边风大带件外套", "山顶温度低十度呢",
    "明天预报有中大雨", "这周气温骤降十度", "太阳出来暖和多了", "空气质量今天优级", "刮大风把伞吹翻了",
    "地面结冰走路小心", "夏天天黑得真晚啊", "冬天早上起不来床", "梅雨季节衣服不干", "空调开二十六度吧",
    "电风扇吹着挺凉快", "暖气今天终于来了", "加湿器记得加水哦", "窗户开条缝透透气", "晚霞今天特别漂亮",
    "月亮又大又圆真美", "出门忘带门禁卡了", "钥匙锁在屋里面了", "叫开锁师傅来一趟", "顺风车车主刚接单",
    "网约车停在路口了", "车牌尾号是六八九", "后备箱放不下两箱", "安全带系好出发啦", "高速服务区歇十分",
    "加油站排了长队", "油价昨晚又涨了点", "骑共享单车过去吧", "步行十分钟就能到", "沿河走走吹吹晚风",
    "这趟旅行玩得开心", "照片拍了好几百张", "精修几张发朋友圈", "特产带回来分大家", "下次放假再去云南",
    "机票淡季便宜一半", "攻略提前做好省心", "护照有效期快到了", "签证材料准备齐全", "换点外币备用着吧",

    # Shopping, delivery & money (70)
    "快递已经到驿站了", "取件码发你帮我拿", "快递柜超期要收费", "顺丰隔天就送到了", "这个包装有点破损",
    "尺码偏小换大一号", "颜色跟图片有点差", "申请七天无理由退", "退款已经原路返回", "运费险直接抵扣了",
    "购物车加了一堆货", "双十一准备买点啥", "这个价格比平时低", "领了满三百减五十", "凑单买包抽纸正好",
    "凑完单其实挺划算", "这款质量确实扎实", "做工精细没有毛刺", "性价比算是很高了", "评价里说容易起球",
    "看买家秀参考一下", "直播间领了个大券", "秒杀一秒就抢光了", "预售还要等半个月", "现货发得比较快些",
    "顺手买两袋洗衣液", "湿纸巾囤了一大箱", "猫粮快见底赶紧买", "猫砂换了个无尘款", "垃圾袋买加厚款的",
    "防晒霜夏天用得快", "洗发水控油效果好", "牙刷头该换新的了", "创可贴家里备一盒", "感冒药过期要扔掉",
    "体温计找不到放哪", "水电费这个月好高", "空调开整夜电费涨", "物业费按年交打折", "燃气费手机直接缴",
    "宽带到期该续费了", "话费余额不足提醒", "流量包月底又不够", "信用卡明天还款日", "账单分期手续费高",
    "房租押一付三压力", "公积金提取到账了", "社保卡去银行激活", "医保报销比例挺高", "个税汇算退了一千",
    "定投基金慢慢攒着", "大额存单利率降了", "买菜比上个月便宜", "水果今年价格偏高", "理发店办卡要谨慎",
    "健身卡办了去三次", "团购券便宜三十块", "电影票选中间排吧", "巨幕厅视觉震撼", "演唱会票根本抢不",
    "书店买了几本新书", "二手平台出个闲置", "同城面交省了运费", "保修卡和发票留好", "延长保修有必要买",
    "家里灯泡坏了一个", "买个暖白光护眼灯", "窗帘遮光效果真好", "枕头换乳胶睡得香", "被子晒过太阳真软",

    # Daily life, feelings, health & social (100)
    "昨晚失眠到三点钟", "中午趴着眯二十分", "困得眼睛睁不开了", "今天精神状态真好", "跑完五公里浑身爽",
    "去健身房练练背吧", "游泳游了一千米累", "周末约场羽毛球吗", "膝盖有点疼歇两天", "久坐腰酸起来活动",
    "脖子僵硬转一转头", "眼睛干涩滴点眼药", "最近掉头发有点多", "坚持早睡早起打卡", "体检报告指标正常",
    "稍微有点缺维生素", "平时多吃绿色蔬菜", "少熬夜多喝白开水", "感冒好得差不多了", "嗓子还有点微痒呢",
    "退烧之后舒服多了", "戴好口罩注意防护", "家里猫又把杯子打", "小狗见到我摇尾巴", "给猫剪指甲好费劲",
    "今天带狗去打疫苗", "猫砂盆刚铲完又拉", "阳台多肉长新芽了", "绿萝浇水别浇太勤", "房间周末大扫除下",
    "衣服洗完挂阳台晒", "床单被套全换新的", "扫地机器人真解放", "洗碗机买完不后悔", "烘干机梅雨季救星",
    "垃圾分类记得做好", "厨余垃圾晚上就倒", "冰箱该除霜清理了", "买个收纳盒整整齐", "桌面收拾完清爽多",
    "最近在追哪部新剧", "昨晚大结局看哭了", "这部电影评分很高", "豆瓣八分以上值得", "综艺笑得肚子疼啊",
    "这首歌循环听一天", "歌单分享我听听看", "周末去看看画展吧", "拍照光线下午最好", "构图往左偏一点点",
    "这张抓拍得真自然", "修完图发原图给我", "好久没回老家看看", "爸妈最近身体好吗", "周末给家里打视频",
    "过节买点特产寄回", "小朋友放暑假了呀", "开学作业写完了吗", "高考成绩今天出来", "考上理想学校真棒",
    "朋友下个月办婚礼", "红包准备包多少呢", "伴郎西装租好了吗", "老同学聚会约周六", "大家变化都挺大的",
    "聊起以前笑个不停", "时间过得可真快呀", "转眼一年又要过去", "今年目标完成一半", "下半年继续努力吧",
    "别给自己太大压力", "心态放平顺其自然", "开心最重要别内耗", "偶尔摆烂充个电吧", "遇到问题一步步解",
    "办法总比困难多呀", "坚持下去肯定能成", "你已经做得很棒了", "别听别人胡说八道", "相信自己的判断力",
    "做决定前多想一天", "冲动消费容易后悔", "先把重要的事做完", "列个清单逐项勾掉", "专注一件事效率高",
    "边看手机边干活慢", "专注模式开半小时", "学英语每天背二十", "坚持读书收获很大", "记笔记方便回头翻",
    "复盘一下今天得失", "明天比今天更好点", "生活中总有小确幸", "傍晚散步心情舒畅", "喝杯热茶慢慢放松",
    "周末睡到自然醒爽", "阳光洒进窗台真暖", "一切都会慢慢变好", "保持热爱奔赴山海", "平凡日子闪闪发光",

    # Extra conversational diversity to guarantee 600 unique 4-8 char sentences (80)
    "帮我查下明天气温", "这个地址写对了吗", "门牌号再确认一下", "楼栋单元别填错了", "手机尾号发给我吧",
    "验证码是四八九二", "大概十分钟后出来", "你先点菜我马上到", "位置发个定位给我", "找不到入口在哪边",
    "从南门进来直走呀", "右转上二楼就能见", "靠窗那桌就是我们", "衣服挂旁边衣架上", "包包放里面安全些",
    "手机借我充会电吧", "充电口是哪一种呀", "这根线支持快充吗", "电量只剩百分之五", "马上开启低电量吧",
    "刚才谁给我打电话", "陌生号码挂掉算了", "好像是快递员打的", "放门口鞋柜上面吧", "家里现在没人在呀",
    "明天上午再配送吧", "东西帮我放前台吧", "下班顺路过去拿走", "这事千万别忘记了", "设个闹钟提醒自己",
    "日程表里加上这条", "提前半小时发提醒", "今天周五心情真好", "明天终于可以歇歇", "周日晚上有点焦虑",
    "周一早上不想上班", "喝杯咖啡提提神吧", "午休时间稍微躺会", "下午三点有点犯困", "吃块巧克力充充能",
    "下班去逛逛超市吧", "顺便买把新鲜青菜", "今晚煮个番茄蛋汤", "西红柿炒蛋最下饭", "排骨炖玉米真香啊",
    "蒜蓉西兰花清脆口", "红烧肉肥而不腻呀", "清蒸鲈鱼火候正好", "醋溜土豆丝切细点", "凉拌黄瓜清爽解腻",
    "煮饺子水开点两次", "汤圆黑芝麻馅好吃", "粽子你爱甜还是咸", "月饼五仁其实还行", "火锅蘸料麻酱最香",
    "油碟加蒜泥和蚝油", "毛肚七上八下最脆", "鸭肠烫十秒就能吃", "虾滑煮浮起来熟了", "宽粉最后下锅吸汁",
    "冰粉解辣来两碗吧", "吃完火锅一身味道", "外套挂阳台吹一晚", "回家赶紧洗个热水", "头发吹干再睡觉哦",
    "面膜敷十五分钟吧", "护肤步骤精简一点", "涂点护手霜防干裂", "冬天嘴唇容易起皮", "多吃水果补维生素",
    "晚上别喝太多浓茶", "睡前少刷短视频呀", "越刷越清醒睡不着", "把手机放远点睡觉", "明天早起去吃早茶",
    "虾饺烧卖凤爪必点", "肠粉滑嫩酱油鲜甜", "红米肠外软里脆香", "蛋挞刚烤出来绝了", "周末幸福感拉满呀",
]


# ==============================================================================
# Group D: 300 Long Conversational Sentences (5 historical anchors + 295 9-18 chars)
# ==============================================================================

GROUP_D_ANCHORS: List[Tuple[str, str]] = [
    ("脑子里全是你", "nao zi li quan shi ni"),
    ("我在挑外卖中", "wo zai tiao wai mai zhong"),
    ("分别什么时候", "fen bie shen me shi hou"),
    ("都是湿的好不好", "dou shi shi de hao bu hao"),
    ("现在我试一下卡不卡", "xian zai wo shi yi xia ka bu ka"),
]

GROUP_D_LONG_SENTENCES: List[str] = [
    # --- 9-11 chars: modal everyday long conversational sentences (180 cases) ---
    # Daily chat & relationship (55)
    "今天下班去吃火锅好不好", "你现在方便接个电话吗", "刚才开会没看消息真抱歉",
    "明早九点地铁口集合别迟", "周末降温出门多穿件外套", "外卖刚点好半小时能送到",
    "你看着有点累早点休息吧", "好久没逛街周六有空吗呀", "路过水果店买了甜草莓吃",
    "现在路上堵还是坐地铁吧", "不好意思久等马上到楼下", "明天去机场记得带充电宝",
    "刚查了下那家店今天休息", "帮我看看哪件衣服更好看", "昨晚睡太晚今天脑子迷糊",
    "路过便利店带瓶冰美式吧", "这次旅游回去好好理照片", "家里猫一直趴在门口等我",
    "取件码发你了麻烦顺路拿", "今天风太大差点把伞吹翻", "明天中午我约了老同学吃",
    "刚才信号差后半句没听清", "这周太忙周五好好放松下", "你是不是又熬夜打游戏了",
    "刚才做饭忘放盐味道好淡", "新电影口碑不错周末去看", "晚上回家把干衣服收进来",
    "今天体检各项指标挺正常", "上次说去云南看看机票吧", "微信聊天记录备份电脑了",
    "明早十点快递上门麻烦给", "这家店不错就是周末排久", "别给太大压力一步步来吧",
    "你放心这事交给我来处理", "洗完澡整个人轻松好多呀", "今天超市蔬菜打折买好多",
    "昨天买的枕头睡着真舒服", "空调调高两度半夜别着凉", "过几天妈妈生日挑份礼物",
    "刚才切菜差点切到手好险", "下班去药店买盒感冒药吧", "听说下周下雨趁晴晒被子",
    "帮我想想上次那家店叫啥", "早高峰地铁挤得进不去门", "水洒桌面还好没淋到电脑",
    "你这次做得非常出色别慌", "吃太辣胃不舒服想喝热粥", "明晚开始坚持散步半小时",
    "定位发我跟着导航走很快", "看见只可爱橘猫在晒太阳", "外套洗完缩水穿起来偏紧",
    "明天不忙陪我去复查好吗", "楼下遇到老邻居聊了一会", "咖啡喝太多晚上又要失眠",
    "提前十分钟出发免得堵车",

    # Workplace & collaboration (60)
    "下午三点评审会改四楼开", "把这周进度表发到工作群", "线上问题找到根因准备发",
    "昨天报销单麻烦领导批下", "最新安装包好了可以测下", "跟产品对齐这期先做核心",
    "下周二上线前把回归跑完", "线上监控报延迟先看发布", "合同条款法务提了三意见",
    "下午两场面试晚点回消息", "指标口径研发产品要对齐", "麻烦运维看下测试连不上",
    "架构图接口文档同步好了", "客户希望周五前看初版稿", "先把灰度切到一成看两时",
    "复盘改进项全部建好工单", "这周工作量饱和下版再排", "帮我拉下七天用户留存表",
    "刚才共享屏幕卡听清楚没", "测试没新问题今晚八点发", "性能优化冷启动快了一半",
    "会议纪要发邮件抄送大家", "下月排班表出来核对时间", "需求涉多系统留足测试窗",
    "供应商报价超预算再谈谈", "代码合并请求提了抽空看", "自动构建报错因依赖没更",
    "新同事明早十点熟悉业务", "这版方案简洁风险低不少", "下班前填周报别等周一早",
    "老板群里问里程碑延没延", "这字段老数据为空要兼容", "明早跟甲方开会准备演示",
    "用户反馈前十问题理好了", "走异步队列主线程就不卡", "上线清单每项要专人确认",
    "内嵌模式点重输拼音残留", "止血修复先合入剩下重构", "站立会每人两分钟说阻塞",
    "本季目标转化率提两个点", "文档权限放开了刷新试试", "昨天故障回滚及时没影响",
    "建好回归门禁不怕盲调了", "出差机票酒店行程单发你", "这月调休记得月底前申请",
    "财务通知发票截止到周五", "深色模式对比度调清楚了", "发现异常日志值班群通知",
    "接口高峰慢加层本地缓存", "实验数据做表汇报会展示", "新版本真机三天内存很稳",
    "旧代码下月换芯整块下线", "先修高优崩溃再磨体验吧", "客户对交付质量非常满意",
    "数据库慢查询是少了索引", "会议室转接头谁有备用的", "脚本本地和集成结果一致",
    "明下午全员大会准时参加", "历史回归锚点全加进语料", "改动前先跑基线确认零退",

    # Tech, keyboard & digital life (45)
    "新九宫格打长句顺手多了", "打字偶尔还会近似词刷屏", "手机升级系统续航更久了",
    "打完长串拼音点重输没清", "九键按偏邻键希望能纠错", "手机复制自动同步电脑爽",
    "语音听写安静环境特别准", "打四字选前两剩拼音保留", "选前段按退格要撤回拼音",
    "电脑写文档手机查资料爽", "新蓝牙耳机降噪坐地铁清", "无线网晚总断是不是老了",
    "手机空间快满得导旧视频", "相册好多重复截图占地方", "屏幕太亮眼酸调成护眼吧",
    "机械键盘清脆回弹很舒服", "扩展坞外接显示一根搞定", "充电宝快充出门不焦虑了",
    "刚下大安装包网速跑百兆", "这款手机夜景进步真明显", "词库干净后再没见乱码词",
    "开了模糊音平翘舌能识别", "长句以前卡现在快得飞起", "平板配笔做笔记方便多了",
    "手表每天提醒改掉久坐了", "软件闪退在草稿箱找回了", "隔空投送原图几秒钟搞定",
    "云盘到期赶紧把文件下回", "磨砂钢化膜防指纹还不错", "路由器放客厅卧室都满格",
    "常用短语快捷回复省一半", "暗黑模式晚上关灯不刺眼", "展开按单字找生僻字超快",
    "左栏连锁两段候选精准多", "上屏选错退格能撤销学习", "旧电脑换固态开机快三倍",
    "蓝牙鼠标充电能用两月呢", "剪贴板历史找链接真方便", "手机发烫先把大游戏关掉",
    "更新版本先试常用句准不", "离线引擎打准句不用联网", "扩展内存压低不会被强杀",
    "收不到验证码开飞行模式", "桌面太乱建文件夹整理下", "浏览器插件拦弹窗清净多",

    # Daily life, food & thoughts (20)
    "昨晚烧烤羊肉串外焦里嫩", "双十一加购物车省了几百", "驿站下班太早总赶不上取",
    "柑橘水分足酸甜停不下来", "周末爬山呼吸空气神清爽", "洗碗机真提升幸福感家电",
    "烘干机梅雨季救全家衣服", "在家炖排骨玉米满屋飘香", "健身三个月精神好了不少",
    "跑完步冲热水澡睡得更香", "把手机放客厅卧室清净多", "运动鞋底软走久脚也不累",
    "网购衣服尺码不准退换烦", "幸好买运费险退大衣不亏", "社区图书馆安静周末看书",
    "加湿器开着早起嗓子不干", "给小猫换无尘猫砂灰尘少", "放假陪爸妈吃团圆饭开心",
    "旅游攻略别排满慢慢逛吧", "海边日出五点起实在太美",

    # --- 12-14 chars: medium-long conversational sentences (80 cases) ---
    "刚收到物业通知明天下午停水检修", "这个周末哪儿也不去只想在家追剧",
    "把刚才拍的合照发原图给我保存下", "在街角找到了小时候爱吃的烤冷面",
    "不管怎么样先吃饱饭再说别的事吧", "把上季度成本核算表发给财务审核",
    "这个页面在低端机滑动略微有点掉", "今天把拖了很久的技术债全清掉了",
    "有不清楚的需求细节找产品确认吧", "接口联调非常顺利预计提前一天完",
    "麻烦把测试账号密码重置我登不进", "发布说明写好了审核完就能发公告",
    "避免发包翻车提交必须先过自动门", "打包瘦身脚本跑完体积降了二十兆",
    "今天效率拉满本周排期任务全做完", "这个异常分支以前漏测现在补上了",
    "下周一早会重点讨论下阶段演进吧", "拉分支忘切基线差点提交到主干上",
    "感谢大家周末加班配合完成迁移呀", "系统切换完成后核心业务恢复平稳",
    "电量低于二十自动切省电模式真好", "录屏记得开麦克风不然没声音的呀",
    "二维码扫不出来通常是屏幕太暗了", "用快捷键切窗口比鼠标点高效太多",
    "这次词库清理完整句首选涨了一截", "打中英文混合不用来回切键盘真香",
    "手写输入拿来查不认识生僻字挺好", "微信语音转文字准确率高几乎不改",
    "重要资料备一份在移动硬盘更安心", "耳机盒忘家里出门没电真是太难受",
    "这个投屏连电视看电影一点都不卡", "电脑风扇变响估计里面灰尘积多了",
    "手机壳发黄了赶紧网上下单换一个", "输入法记住我常用专业词打字快多",
    "把手机半年没打开的应用全卸载了", "早知道堵车这么狠我就早出门廿分",
    "高铁上信号时好时坏干脆眯会睡觉", "酒店早餐挺丰富现煮牛肉面很好吃",
    "去博物馆记得提前三天公众号约票", "逛超市本来只买牛奶结果买满一车",
    "以前总熬夜刷视频第二天困得难受", "理发师说只剪一点结果直接剪一半",
    "今年冬天冷得更早暖气开着才舒服", "阳台绿萝长势喜人剪下来插瓶好看",
    "宠物医院做全面体检价格跟人一样", "老家寄来的腊肉香肠蒸熟下饭绝配",
    "过年抢火车票比演唱会还紧张呢呀", "好在候补昨天兑现了石头总算落地",
    "山顶风大雾浓穿冲锋衣挡风很实用", "旅行回来最不想面对收拾满箱脏衣",
    "朋友推荐的私房菜藏巷子里超惊艳", "夏天冰西瓜配空调是简单的快乐呀",
    "冬天围着吃热乎羊肉火锅太幸福了", "下午来杯手冲咖啡配小蛋糕满血了",
    "最近学做减脂餐少油少盐也挺好吃", "每天喝够两升水皮肤状态变好点了",
    "医生叮嘱少吃夜宵规律作息最重要", "久坐办公每小时起来拉伸护腰椎呀",
    "盯屏幕太久抽空看看窗外绿色植物", "老同学聚会聊宿舍趣事笑出眼泪了",
    "毕业几年各自奔忙凑齐吃饭不容易", "有烦心事找朋友倾诉完心里敞亮多",
    "走不出去的坎过半年回头看很平常", "把大目标拆成每天小步焦虑感就小",
    "专注做好眼前事结果往往不会太差", "与其羡慕别人不如经营自己的日常",
    "睡前看半小时纸质书确实睡得更香", "周末早起逛菜市场满满人间烟火气",
    "路边烤红薯香气扑鼻冬天捧着暖手", "下雨天听雨声窝沙发喝热茶太惬意",
    "地铁口煎饼排长队但味道确实值得", "小区门口开了便利店半夜买东西便",
    "停车位越来越紧晚回来得停到路边", "物业把小区路灯全换成了亮节能灯",
    "晚饭后沿河边散步吹微风烦恼全消", "今天去银行办业务居然十分钟搞定",
    "政务大厅很多证明手机就能直接办", "公积金按月自动扣还房贷省跑腿了",
    "信用卡设好自动还款就不怕逾期啦", "买东西前先想家里缺不缺减少乱买",

    # --- 15-18 chars: ultra-long stress sentences covering 15, 16, 17, 18 chars (35 cases) ---
    "断舍离清掉一整箱旧杂物房间瞬间宽敞多",
    "书架上积灰的几本书这个月计划全翻看完",
    "听播客成了我每天上下班通勤路上的陪伴",
    "遇到喜欢的歌单曲循环几十遍都不会腻味",
    "周末和朋友去打两小时羽毛球出了一身汗",
    "游泳馆水温刚好游完之后疲劳瞬间一扫空",
    "刚学会做番茄牛腩全家吃完都夸不输饭店",
    "厨房备齐常用调料下班二十分钟炒两个菜",
    "买了个定时电饭煲早上醒来就有热白粥喝",
    "冰箱门上的磁贴收集了去过每座城市纪念",
    "拍完照片顺手按月份建文件夹以后好找多",
    "手机相册每年自动生成的回忆视频真感慨",
    "给家里老人换了大字手机以后发微信顺手",
    "教父母怎么识别陌生诈骗电话比啥都重要",
    "节假日高速免费但堵车太狠不如错峰出发",
    "自驾游带好应急电源和胎压计路上更有底",
    "服务区休息一刻钟活动腿脚别疲劳驾驶哦",
    "天气晴朗的时候能从阳台看到远处山峰线",
    "傍晚天空飘着粉紫色晚霞路人都停下拍照",
    "秋天银杏叶全黄时公园美得像一幅油画呀",
    "春天柳枝抽出嫩芽空气里都是淡淡青草味",
    "夏天傍晚雷阵雨来得急雨后空气格外清新",
    "冬天第一场雪落下来整个城市安静了下来",
    "一年四季各有各的风景用心感受每天不白",
    "明天又是崭新的一周睡个好觉元气满满吧",
    "提前把明天要穿的衣服搭好早上多睡十分",
    "出门前检查水电燃气门窗关好习惯最稳妥",
    "备忘录里记下的待办事项划掉一条就爽快",
    "工作再忙也要记得按时吃饭别把胃饿坏了",
    "朋友之间真诚相处偶尔一两句问候就温暖",
    "愿我们都能在忙碌生活里留住从容与热爱",
    "今天这份外卖送得超快拿到手还是滚烫的",
    "刚才路过面包房刚出炉牛角包香得我买了",
    "这杯生椰拿铁不加糖喝起来刚好顺口香浓",
    "不管未来计划怎么变先把今天的步走扎实",
]


# ==============================================================================
# Group E: 200 Fault-Tolerance & Fuzzy-Pinyin Cases
# ==============================================================================

GROUP_E_BASE_PHRASES: List[str] = [
    # 50 for adjacent_sub
    "今天天气真好", "晚上吃什么", "马上就到了", "不好意思呀", "辛苦你了呀",
    "帮我看看吧", "我先去忙了", "明天见个面", "现在方便吗", "已经到家了",
    "手机没电了", "电脑卡住了", "外卖还没到", "奶茶少冰糖", "火锅太香了",
    "地铁太挤了", "路上有点堵", "方案发给你", "下午两点会", "需求已确认",
    "测试通过了", "上线没问题", "记得交周报", "下周去出差", "报销审批中",
    "快递到了吗", "取件码发我", "帮我带杯水", "周末有空吗", "早点休息吧",
    "注意保暖哦", "别忘了带伞", "刚忙完工作", "有点累了呢", "笑死我了呀",
    "真的太棒了", "完全没问题", "差不多就行", "听你的安排", "先这样定吧",
    "回头再联系", "感觉挺不错", "稍微等一下", "正在处理中", "信号不太好",
    "重新发一遍", "文件打不开", "密码输错了", "蓝牙连不上", "屏幕太亮了",
    # 40 for omit_1
    "今天晚上吃火锅", "明天上午开周会", "帮我看一下文档", "外卖已经在路上", "不好意思回晚了",
    "手机掉电有点快", "无线网又断线了", "快递放在驿站了", "周末一起看电影", "记得多穿点衣服",
    "刚刚在开评审会", "进度同步给大家", "系统更新很流畅", "候选词准了很多", "键盘手感真舒服",
    "九宫格打字很快", "语音转写挺准确", "剪贴板同步方便", "电脑重启一下吧", "充电宝记得带好",
    "地铁早高峰好挤", "高架桥上堵死了", "飞机晚点半小时", "酒店离车站很近", "门票提前预约好",
    "双十一买了很多", "满减优惠挺划算", "尺码偏小换大号", "退款已经到账了", "水电费这个月高",
    "房租下周该交了", "昨晚失眠没睡好", "中午眯了二十分", "去健身房练一会", "今天跑了五公里",
    "猫粮快吃完了呀", "阳台衣服收进来", "房间打扫干净了", "晚霞今天真漂亮", "保持开心最重要",
    # 40 for extra_1
    "我们一会儿见", "你在哪里呀", "明天几点出发", "中午点外卖吧", "冰美式不加糖",
    "方案修改好了", "上线清单核对", "日志发群里看", "代码评审通过", "会议纪要发下",
    "蓝牙耳机没电", "路由器重启下", "清理缓存空间", "备份照片云端", "软件闪退几次",
    "验证码收不到", "指纹解锁失灵", "截屏快捷键啥", "隔空投送失败", "网盘链接过期",
    "公交车快到了", "打车排队太久", "停车场没车位", "高铁票抢到了", "登机口换号了",
    "行李箱要托运", "过安检拿电脑", "海边风特别大", "明天预报下雨", "气温骤降十度",
    "快递包装破损", "运费险抵扣了", "购物车加满货", "质量确实扎实", "性价比很高呀",
    "理发店办卡慎", "电影票选中间", "书店买两本书", "家里灯泡坏了", "枕头换乳胶的",
    # 35 for fuzzy_flat_retroflex (z/zh, c/ch, s/sh)
    "知道了吗", "正在忙呢", "自己注意", "直接开始", "准备好了",
    "什么时候", "是不是呀", "手机充电", "时间不够", "事情很多",
    "吃什么饭", "出门带伞", "处理一下", "出差几天", "差不多吧",
    "随便吃点", "算了吧你", "送过来了", "速度很快", "搜索一下",
    "怎么回事", "早上好呀", "在路上呢", "再见啦哦", "最近怎样",
    "测试一下", "参加会议", "菜单发我", "操作简单", "草稿保存",
    "稍微等等", "上班打卡", "收到消息", "试试看吧", "数字不对",
    # 35 for fuzzy_nasal_nl_fh (an/ang, en/eng, in/ing, n/l, f/h)
    "方案评审", "房间很大", "方便说话", "放假安排", "返回主页",
    "很认真呀", "根本不行", "更新版本", "功能正常", "声音太小",
    "今天很忙", "进来看下", "已经到了", "应该可以", "影响不大",
    "明白了吗", "明天上午", "名字写错", "屏幕亮度", "冷静一下",
    "你好呀亲", "哪里见面", "努力工作", "能力很强", "内容不错",
    "来不及了", "联系我吧", "路上小心", "离开这里", "蓝牙连接",
    "非常感谢", "发现问题", "回复消息", "还是这个", "好好休息",
]


def apply_adjacent_sub(clean_digits: str, rng: random.Random) -> Tuple[str, str]:
    # Pick an interior digit to substitute with a physically adjacent T9 key
    idx = rng.randrange(1, max(2, len(clean_digits) - 1))
    orig = clean_digits[idx]
    alt = rng.choice(T9_NEIGHBORS[orig])
    noisy = clean_digits[:idx] + alt + clean_digits[idx + 1 :]
    return noisy, f"pos={idx}:{orig}->{alt}"


def apply_omit_1(clean_digits: str, rng: random.Random) -> Tuple[str, str]:
    idx = rng.randrange(1, max(2, len(clean_digits) - 1))
    orig = clean_digits[idx]
    noisy = clean_digits[:idx] + clean_digits[idx + 1 :]
    return noisy, f"omit_pos={idx}:{orig}"


def apply_extra_1(clean_digits: str, rng: random.Random) -> Tuple[str, str]:
    idx = rng.randrange(1, max(2, len(clean_digits) - 1))
    orig = clean_digits[idx]
    extra = rng.choice([orig] + T9_NEIGHBORS[orig])
    noisy = clean_digits[:idx] + extra + clean_digits[idx:]
    return noisy, f"extra_pos={idx}:+{extra}"


def apply_fuzzy_flat_retroflex(clean_pinyin: str) -> Tuple[str, str, str]:
    syls = clean_pinyin.split()
    changed = ""
    for i, s in enumerate(syls):
        if s.startswith(("zh", "ch", "sh")):
            ns = s[0] + s[2:]
            changed = f"{s}->{ns}"
            syls[i] = ns
            break
        if s.startswith(("z", "c", "s")) and not s.startswith(("zh", "ch", "sh")):
            ns = s[0] + "h" + s[1:]
            changed = f"{s}->{ns}"
            syls[i] = ns
            break
    if not changed:
        raise ValueError(f"No z/c/s/zh/ch/sh syllable in {clean_pinyin!r}")
    noisy_py = " ".join(syls)
    return noisy_py, py_to_t9(noisy_py), changed


def apply_fuzzy_nasal_nl_fh(clean_pinyin: str) -> Tuple[str, str, str]:
    syls = clean_pinyin.split()
    changed = ""
    for i, s in enumerate(syls):
        for a, b in (("ang", "an"), ("eng", "en"), ("ing", "in")):
            if s.endswith(a):
                ns = s[: -len(a)] + b
                changed = f"{s}->{ns}"
                syls[i] = ns
                break
            if s.endswith(b):
                ns = s[: -len(b)] + a
                changed = f"{s}->{ns}"
                syls[i] = ns
                break
        if changed:
            break
        if s.startswith("n") and len(s) >= 2:
            ns = "l" + s[1:]
            changed = f"{s}->{ns}"
            syls[i] = ns
            break
        if s.startswith("l") and len(s) >= 2:
            ns = "n" + s[1:]
            changed = f"{s}->{ns}"
            syls[i] = ns
            break
        if s.startswith("f") and len(s) >= 2:
            ns = "h" + s[1:]
            changed = f"{s}->{ns}"
            syls[i] = ns
            break
        if s.startswith("h") and len(s) >= 2:
            ns = "f" + s[1:]
            changed = f"{s}->{ns}"
            syls[i] = ns
            break
    if not changed:
        raise ValueError(f"No nasal/nl/fh syllable in {clean_pinyin!r}")
    noisy_py = " ".join(syls)
    return noisy_py, py_to_t9(noisy_py), changed


# ==============================================================================
# Group F: 200 Interactive State Machine Scripts (6 UX scenarios)
# ==============================================================================

F_PARTIAL_PAIRS: List[Tuple[str, str]] = [
    # 40 (prefix_word, tail_word) for partial_select_keep_tail
    ("今天", "晚上"), ("明天", "上午"), ("公司", "开会"), ("手机", "充电"), ("电脑", "重启"),
    ("我们", "一起"), ("大家", "辛苦"), ("项目", "进度"), ("需求", "评审"), ("系统", "更新"),
    ("外卖", "到了"), ("奶茶", "好喝"), ("火锅", "真香"), ("地铁", "很挤"), ("天气", "很好"),
    ("快递", "驿站"), ("周末", "休息"), ("晚上", "加班"), ("工作", "顺利"), ("朋友", "聚会"),
    ("方案", "通过"), ("问题", "解决"), ("版本", "上线"), ("测试", "环境"), ("数据", "同步"),
    ("键盘", "好用"), ("候选", "排序"), ("长句", "输入"), ("内存", "占用"), ("语音", "转写"),
    ("咖啡", "提神"), ("水果", "新鲜"), ("电影", "好看"), ("酒店", "退房"), ("机票", "便宜"),
    ("健康", "重要"), ("体检", "正常"), ("运动", "锻炼"), ("睡觉", "太晚"), ("开心", "就好"),
]

F_UNDO_PAIRS: List[Tuple[str, str]] = [
    # 35 (prefix_word, tail_word) for partial_select_backspace_undo
    ("今天", "天气"), ("明天", "开会"), ("现在", "方便"), ("大家", "一起"), ("我们", "出发"),
    ("手机", "没电"), ("电脑", "死机"), ("网络", "延迟"), ("快递", "到了"), ("外卖", "还没"),
    ("方案", "修改"), ("需求", "对齐"), ("进度", "同步"), ("问题", "定位"), ("系统", "升级"),
    ("周末", "安排"), ("晚上", "吃饭"), ("中午", "休息"), ("早上", "起床"), ("下午", "面试"),
    ("地铁", "太挤"), ("路上", "堵车"), ("机场", "安检"), ("高铁", "晚点"), ("酒店", "不错"),
    ("奶茶", "少冰"), ("咖啡", "加奶"), ("火锅", "好吃"), ("烧烤", "真香"), ("水果", "很甜"),
    ("键盘", "顺手"), ("屏幕", "太亮"), ("耳机", "降噪"), ("内存", "够用"), ("电池", "耐用"),
]

F_MULTILOCK_ITEMS: List[Tuple[str, str, str, str]] = [
    # 35 (word, syl1, syl2, tail_word) -> full target = 3-4 chars, lock syl1 then syl2, then backspace into syl2
    ("是不是吧", "shi", "bu", "shi"), ("什么时候", "shen", "me", "shi"), ("没有问题", "mei", "you", "wen"),
    ("今天晚上", "jin", "tian", "wan"), ("明天上午", "ming", "tian", "shang"), ("大家辛苦", "da", "jia", "xin"),
    ("我们一起", "wo", "men", "yi"), ("现在开始", "xian", "zai", "kai"), ("手机充电", "shou", "ji", "chong"),
    ("电脑重启", "dian", "nao", "chong"), ("需求评审", "xu", "qiu", "ping"), ("项目进度", "xiang", "mu", "jin"),
    ("系统更新", "xi", "tong", "geng"), ("测试环境", "ce", "shi", "huan"), ("版本上线", "ban", "ben", "shang"),
    ("外卖到了", "wai", "mai", "dao"), ("奶茶好喝", "nai", "cha", "hao"), ("火锅真香", "huo", "guo", "zhen"),
    ("地铁太挤", "di", "tie", "tai"), ("天气不错", "tian", "qi", "bu"), ("快递驿站", "kuai", "di", "yi"),
    ("周末休息", "zhou", "mo", "xiu"), ("晚上加班", "wan", "shang", "jia"), ("工作顺利", "gong", "zuo", "shun"),
    ("朋友聚会", "peng", "you", "ju"), ("方案通过", "fang", "an", "tong"), ("问题解决", "wen", "ti", "jie"),
    ("数据同步", "shu", "ju", "tong"), ("键盘好用", "jian", "pan", "hao"), ("候选排序", "hou", "xuan", "pai"),
    ("长句输入", "chang", "ju", "shu"), ("内存占用", "nei", "cun", "zhan"), ("语音转写", "yu", "yin", "zhuan"),
    ("咖啡提神", "ka", "fei", "ti"), ("水果新鲜", "shui", "guo", "xin"),
]

F_MIXED_ALNUM_ITEMS: List[Tuple[str, str, str]] = [
    # 30 (prefix_word, mid_ascii, tail_word)
    ("版本", "v1", "上线"), ("第", "10", "次"), ("手机", "iOS", "更新"),
    ("测试", "CI", "通过"), ("接口", "API", "文档"), ("内存", "100", "兆"),
    ("电脑", "Mac", "同步"), ("使用", "T9", "键盘"), ("连接", "WiFi", "网络"),
    ("发布", "PR", "合并"), ("打开", "App", "设置"), ("导出", "PDF", "文件"),
    ("安装", "IPA", "包"), ("模型", "LM", "打分"), ("保存", "JSON", "报告"),
    ("运行", "100", "例"), ("支持", "UTF", "编码"), ("开启", "VPN", "代理"),
    ("修复", "Bug", "问题"), ("提升", "MRR", "指标"), ("优化", "CPU", "占用"),
    ("配置", "YAML", "文件"), ("上传", "Git", "仓库"), ("发送", "HTTP", "请求"),
    ("查看", "Log", "日志"), ("升级", "SDK", "版本"), ("切换", "UI", "主题"),
    ("复制", "URL", "链接"), ("校验", "SHA", "哈希"), ("压缩", "ZIP", "包"),
]

F_UNDO_LEARN_WORDS: List[str] = [
    # 30 2-3 char common words whose T9 code has >= 3 candidates so picking #3 tests real learning undo
    "你好", "我们", "今天", "明天", "没有", "可以", "时候", "什么", "知道", "怎么",
    "手机", "电脑", "外卖", "奶茶", "火锅", "地铁", "天气", "工作", "公司", "朋友",
    "方案", "进度", "系统", "测试", "版本", "键盘", "问题", "时间", "地方", "大家",
]

F_RESET_ITEMS: List[Tuple[str, str, str, str]] = [
    # 30 (dirty_word, optional_lock_syl, probe_word, probe_py)
    ("脑子里全是你", "nao", "你好", "ni hao"),
    ("我在挑外卖中", "wo", "我们", "wo men"),
    ("分别什么时候", "fen", "今天", "jin tian"),
    ("都是湿的好不好", "dou", "好的", "hao de"),
    ("现在我试一下卡不卡", "xian", "没有", "mei you"),
    ("今天晚上吃什么", "jin", "可以", "ke yi"),
    ("帮我看看这个", "bang", "什么", "shen me"),
    ("我先去忙了", "wo", "知道", "zhi dao"),
    ("有点卡顿啊", "you", "手机", "shou ji"),
    ("明天上午开周会", "ming", "电脑", "dian nao"),
    ("方案发你邮箱了", "fang", "外卖", "wai mai"),
    ("测试环境已经部署", "ce", "奶茶", "nai cha"),
    ("线上报警怎么回事", "xian", "火锅", "huo guo"),
    ("十分钟内修复上线", "shi", "地铁", "di tie"),
    ("周报下班前记得交", "zhou", "天气", "tian qi"),
    ("报销单已经提交了", "", "工作", "gong zuo"),
    ("新同事今天刚入职", "", "公司", "gong si"),
    ("无线网又连不上了", "", "朋友", "peng you"),
    ("充电宝记得充满电", "", "方案", "fang an"),
    ("蓝牙耳机连不上手机", "", "进度", "jin du"),
    ("快递已经到驿站了", "", "系统", "xi tong"),
    ("退款已经原路返回", "", "测试", "ce shi"),
    ("购物车加了一堆货", "", "版本", "ban ben"),
    ("昨晚失眠到三点钟", "", "键盘", "jian pan"),
    ("体检报告指标正常", "", "问题", "wen ti"),
    ("明天预报有中到大雨", "", "时间", "shi jian"),
    ("高铁票抢到没有呀", "", "地方", "di fang"),
    ("飞机因为天气延误", "", "大家", "da jia"),
    ("周末约场羽毛球吗", "", "开心", "kai xin"),
    ("一切都会慢慢变好", "", "晚安", "wan an"),
]


def build_corpus() -> List[Dict[str, object]]:
    ann = RimePinyinAnnotator(SHARED_SUPPORT)
    rng = random.Random(20261231)
    cases: List[Dict[str, object]] = []

    # --- Group A: exactly 200 unique (digits, target) short-code cases ---
    seen_a: Set[Tuple[str, str]] = set()
    a_list: List[Tuple[str, str, str, str]] = []
    for digits, target, py, subtag in GROUP_A_ITEMS:
        if len(digits) not in (1, 2):
            continue
        if (digits, target) in seen_a:
            continue
        # Validate pinyin matches target chars & digits is valid prefix/jianpin/full T9
        ann.validate(target, py)
        full_t9 = py_to_t9(py)
        syl_initials_t9 = "".join(T9_MAP[s[0]] for s in py.split())
        if not (full_t9.startswith(digits) or syl_initials_t9 == digits or full_t9 == digits):
            continue
        seen_a.add((digits, target))
        a_list.append((digits, target, py, subtag))
        if len(a_list) == 200:
            break
    assert len(a_list) == 200, f"Group A count {len(a_list)} != 200"
    for idx, (digits, target, py, subtag) in enumerate(a_list, 1):
        cases.append({
            "id": f"A{idx:03d}",
            "group": "A",
            "category": "short_code_high_freq",
            "subtag": subtag,
            "target": target,
            "pinyin": py,
            "digits": digits,
            "tags": ["short_code", subtag],
        })

    # --- Group B: exactly 500 unique 2-3 char everyday words (4 domains × 125) ---
    b_domains = [
        ("colloquial", GROUP_B_COLLOQUIAL),
        ("workplace", GROUP_B_WORKPLACE),
        ("daily_life", GROUP_B_DAILY_LIFE),
        ("digital_tech", GROUP_B_DIGITAL_TECH),
    ]
    seen_b: Set[str] = set()
    b_idx = 0
    for domain, raw_words in b_domains:
        domain_words: List[str] = []
        for w in raw_words:
            if w in seen_b:
                continue
            if not (2 <= len(w) <= 3 and all(is_cjk(c) for c in w)):
                continue
            seen_b.add(w)
            domain_words.append(w)
            if len(domain_words) == 125:
                break
        assert len(domain_words) == 125, f"Group B domain {domain} has {len(domain_words)} != 125"
        for w in domain_words:
            b_idx += 1
            py = ann.annotate(w)
            ann.validate(w, py)
            cases.append({
                "id": f"B{b_idx:03d}",
                "group": "B",
                "category": "everyday_word_2_3",
                "domain": domain,
                "target": w,
                "pinyin": py,
                "digits": py_to_t9(py),
                "tags": ["word_2_3", domain],
            })
    assert b_idx == 500, f"Group B count {b_idx} != 500"

    # --- Group C: exactly 600 unique 4-8 CJK char everyday sentences ---
    seen_c: Set[str] = set()
    c_clean: List[str] = []
    for sent in GROUP_C_SENTENCES:
        # Strip any accidental ASCII so C is pure Chinese 4-8 chars
        s = "".join(ch for ch in sent if is_cjk(ch))
        if not (4 <= len(s) <= 8) or s in seen_c:
            continue
        seen_c.add(s)
        c_clean.append(s)
        if len(c_clean) == 600:
            break
    assert len(c_clean) == 600, f"Group C count {len(c_clean)} != 600"
    for idx, sent in enumerate(c_clean, 1):
        py = ann.annotate(sent)
        ann.validate(sent, py)
        cases.append({
            "id": f"C{idx:03d}",
            "group": "C",
            "category": "short_sentence_4_8",
            "target": sent,
            "pinyin": py,
            "digits": py_to_t9(py),
            "tags": ["sentence_4_8"],
        })

    # --- Group D: exactly 300 (5 historical anchors + 295 9-18 CJK char sentences) ---
    d_idx = 0
    seen_d: Set[str] = set()
    for target, py in GROUP_D_ANCHORS:
        d_idx += 1
        ann.validate(target, py)
        seen_d.add(target)
        cases.append({
            "id": f"D{d_idx:03d}",
            "group": "D",
            "category": "long_sentence_9_18",
            "target": target,
            "pinyin": py,
            "digits": py_to_t9(py),
            "tags": ["long_sentence", "anchor"],
        })
    for sent in GROUP_D_LONG_SENTENCES:
        s = "".join(ch for ch in sent if is_cjk(ch))
        if not (9 <= len(s) <= 18) or s in seen_d:
            continue
        seen_d.add(s)
        d_idx += 1
        py = ann.annotate(s)
        ann.validate(s, py)
        cases.append({
            "id": f"D{d_idx:03d}",
            "group": "D",
            "category": "long_sentence_9_18",
            "target": s,
            "pinyin": py,
            "digits": py_to_t9(py),
            "tags": ["long_sentence"],
        })
        if d_idx == 300:
            break
    assert d_idx == 300, f"Group D count {d_idx} != 300"

    # --- Group E: exactly 200 fault-tolerance & fuzzy-pinyin cases ---
    assert len(GROUP_E_BASE_PHRASES) == 200, f"Group E base phrases {len(GROUP_E_BASE_PHRASES)} != 200"
    e_specs = (
        [("adjacent_sub", p) for p in GROUP_E_BASE_PHRASES[0:50]]
        + [("omit_1", p) for p in GROUP_E_BASE_PHRASES[50:90]]
        + [("extra_1", p) for p in GROUP_E_BASE_PHRASES[90:130]]
        + [("fuzzy_flat_retroflex", p) for p in GROUP_E_BASE_PHRASES[130:165]]
        + [("fuzzy_nasal_nl_fh", p) for p in GROUP_E_BASE_PHRASES[165:200]]
    )
    for idx, (ntype, target) in enumerate(e_specs, 1):
        clean_py = ann.annotate(target)
        ann.validate(target, clean_py)
        clean_digits = py_to_t9(clean_py)
        noisy_py = clean_py
        if ntype == "adjacent_sub":
            noisy_digits, detail = apply_adjacent_sub(clean_digits, rng)
        elif ntype == "omit_1":
            noisy_digits, detail = apply_omit_1(clean_digits, rng)
        elif ntype == "extra_1":
            noisy_digits, detail = apply_extra_1(clean_digits, rng)
        elif ntype == "fuzzy_flat_retroflex":
            noisy_py, noisy_digits, detail = apply_fuzzy_flat_retroflex(clean_py)
        elif ntype == "fuzzy_nasal_nl_fh":
            noisy_py, noisy_digits, detail = apply_fuzzy_nasal_nl_fh(clean_py)
        else:
            raise ValueError(ntype)
        cases.append({
            "id": f"E{idx:03d}",
            "group": "E",
            "category": "tolerance_and_fuzzy",
            "noise_type": ntype,
            "noise_detail": detail,
            "target": target,
            "clean_pinyin": clean_py,
            "pinyin": noisy_py,
            "clean_digits": clean_digits,
            "digits": noisy_digits,
            "tags": ["tolerance_fuzzy", ntype],
        })

    # --- Group F: exactly 200 interactive state-machine scripts ---
    f_idx = 0
    # 1. partial_select_keep_tail (40)
    for pref, tail in F_PARTIAL_PAIRS:
        f_idx += 1
        full = pref + tail
        pref_py = ann.annotate(pref)
        tail_py = ann.annotate(tail)
        full_py = f"{pref_py} {tail_py}"
        ann.validate(full, full_py)
        cases.append({
            "id": f"F{f_idx:03d}",
            "group": "F",
            "category": "state_machine",
            "scenario": "partial_select_keep_tail",
            "target": full,
            "pinyin": full_py,
            "digits": py_to_t9(full_py),
            "params": {
                "digits": py_to_t9(full_py),
                "prefix_word": pref,
                "prefix_digits": py_to_t9(pref_py),
                "tail_word": tail,
                "tail_digits": py_to_t9(tail_py),
            },
            "tags": ["state_machine", "partial_select_keep_tail"],
        })

    # 2. partial_select_backspace_undo (35)
    for pref, tail in F_UNDO_PAIRS:
        f_idx += 1
        full = pref + tail
        pref_py = ann.annotate(pref)
        tail_py = ann.annotate(tail)
        full_py = f"{pref_py} {tail_py}"
        ann.validate(full, full_py)
        cases.append({
            "id": f"F{f_idx:03d}",
            "group": "F",
            "category": "state_machine",
            "scenario": "partial_select_backspace_undo",
            "target": full,
            "pinyin": full_py,
            "digits": py_to_t9(full_py),
            "params": {
                "digits": py_to_t9(full_py),
                "prefix_word": pref,
                "prefix_digits": py_to_t9(pref_py),
                "tail_word": tail,
                "tail_digits": py_to_t9(tail_py),
            },
            "tags": ["state_machine", "partial_select_backspace_undo"],
        })

    # 3. multi_lock_then_backspace (35)
    for word, syl1, syl2, _ in F_MULTILOCK_ITEMS:
        f_idx += 1
        py = ann.annotate(word)
        ann.validate(word, py)
        syls = py.split()
        assert syls[0] == syl1 and syls[1] == syl2, f"Lock mismatch on {word}: {syls} vs {syl1},{syl2}"
        d1 = py_to_t9(syl1)
        d2 = py_to_t9(syl2)
        full_digits = py_to_t9(py)
        cases.append({
            "id": f"F{f_idx:03d}",
            "group": "F",
            "category": "state_machine",
            "scenario": "multi_lock_then_backspace",
            "target": word,
            "pinyin": py,
            "digits": full_digits,
            "params": {
                "digits": full_digits,
                "lock1_pos": 0,
                "lock1_len": len(d1),
                "lock1_syl": syl1,
                "lock2_pos": len(d1),
                "lock2_len": len(d2),
                "lock2_syl": syl2,
            },
            "tags": ["state_machine", "multi_lock_then_backspace"],
        })

    # 4. mixed_alnum_prefix_select (30)
    for pref, mid, tail in F_MIXED_ALNUM_ITEMS:
        f_idx += 1
        pref_py = ann.annotate(pref)
        tail_py = ann.annotate(tail)
        ann.validate(pref, pref_py)
        ann.validate(tail, tail_py)
        target = f"{pref}{mid}{tail}"
        cases.append({
            "id": f"F{f_idx:03d}",
            "group": "F",
            "category": "state_machine",
            "scenario": "mixed_alnum_prefix_select",
            "target": target,
            "pinyin": f"{pref_py} {mid} {tail_py}",
            "digits": py_to_t9(pref_py) + mid + py_to_t9(tail_py),
            "params": {
                "prefix_word": pref,
                "prefix_digits": py_to_t9(pref_py),
                "mid_ascii": mid,
                "tail_word": tail,
                "tail_digits": py_to_t9(tail_py),
            },
            "tags": ["state_machine", "mixed_alnum_prefix_select"],
        })

    # 5. post_commit_backspace_undo_learn (30)
    for word in F_UNDO_LEARN_WORDS:
        f_idx += 1
        py = ann.annotate(word)
        ann.validate(word, py)
        digits = py_to_t9(py)
        cases.append({
            "id": f"F{f_idx:03d}",
            "group": "F",
            "category": "state_machine",
            "scenario": "post_commit_backspace_undo_learn",
            "target": word,
            "pinyin": py,
            "digits": digits,
            "params": {
                "digits": digits,
            },
            "tags": ["state_machine", "post_commit_backspace_undo_learn"],
        })

    # 6. reset_clears_all_state (30)
    for dirty, lock_syl, probe, probe_py in F_RESET_ITEMS:
        f_idx += 1
        dirty_py = ann.annotate(dirty)
        ann.validate(dirty, dirty_py)
        ann.validate(probe, probe_py)
        dirty_digits = py_to_t9(dirty_py)
        probe_digits = py_to_t9(probe_py)
        cases.append({
            "id": f"F{f_idx:03d}",
            "group": "F",
            "category": "state_machine",
            "scenario": "reset_clears_all_state",
            "target": probe,
            "pinyin": f"{dirty_py} -> {probe_py}",
            "digits": dirty_digits,
            "params": {
                "digits": dirty_digits,
                "lock_syl": lock_syl,
                "lock_len": len(py_to_t9(lock_syl)) if lock_syl else 0,
                "probe_digits": probe_digits,
                "probe_target": probe,
            },
            "tags": ["state_machine", "reset_clears_all_state"],
        })

    assert f_idx == 200, f"Group F count {f_idx} != 200"
    assert len(cases) == 2000, f"Total corpus size {len(cases)} != 2000"
    return cases


def main() -> int:
    cases = build_corpus()
    out_path = SCRIPT_DIR / "corpus_v1.jsonl"
    with out_path.open("w", encoding="utf-8") as f:
        for c in cases:
            f.write(json.dumps(c, ensure_ascii=False) + "\n")

    counts: Dict[str, int] = {}
    for c in cases:
        g = str(c["group"])
        counts[g] = counts.get(g, 0) + 1
    print(f"Generated {out_path} with {len(cases)} validated cases: {counts}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
