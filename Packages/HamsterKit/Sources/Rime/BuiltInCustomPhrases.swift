//
//  BuiltInCustomPhrases.swift
//  HamsterKit
//
//  【已下线】播种已删除 (build #53 回归修复, 2026-11-26):
//  这 22 个词曾由 seed() 播进 custom_phrase.txt, 结果 custom_phrase
//  的 initial_quality 99 让它们在最短 9 键码上压过词典词和用户学习
//  (96“在哪”盖住“我”, 打多少次都上不了 #1; 忘词删不掉; 置顶没用),
//  seed() 已删除, 本文件只剩清理清单的用途:
//  migrateCustomPhrasesRemoveSeededBuiltinsIfNeeded() 按 (词, 码)
//  精确匹配清掉残留。哈哈走 T9SyllableInitials 的 derive 规则,
//  QQ 走正经词典机制, 不再走 quality 99 的补位。
//
//  内置自定义短语 (第 3 项: 44 哈哈 / 77 QQ 的系统性修复):
//  一组日常词, 靠 T9SyllableInitials 的 derive 规则出不来
//  (不是权重低, 是机制问题——见下), 所以走 custom_phrase 补位。
//
//  为什么是补位、不是改大词典权重:
//  这些词在 cn_dicts/base.dict.yaml 里的权重本来就低, 但改大词典
//  不是办法: (1) rime-ice.zip 是上游原样克隆, 打补丁改它会被下次
//  同步覆盖; (2) 权重是全局的, 改了会影响 26 键全拼的排序。
//  custom_phrase 是 schema 本来就加载的机制 (rime_ice/t9 两个 schema
//  都有 table_translator@custom_phrase, user_dict 分别是
//  custom_phrase / custom_phrase_t9, initial_quality: 99),
//  词组只在自己的编码下出现, 不影响别的输入。
//
//  权重为什么不起作用 (实测结论, 别再调权重):
//  .txt 的权重列在 librime 里不是直接当权重用的——
//  table_db.cc 的 rime_table_entry_parser 把它当 commits,
//  dee 固定为 (commits+1)/1e8 ≈ 0; user_dictionary.cc 的
//  CreateDictEntry 再算 e->weight = log(formula_p(...)) + 1.0,
//  dee≈0 时 quality ≈ initial_quality (99) + 约 0。
//  rig 实测: 权重 0 / 12 / 1000 三档, 同一词的排名完全一样
//  (QQ 77 #1、哼哼 44 #2、哭哭 55 #1、汪汪 99 #4)。
//  所以补位是二元的: 播进去就落在该编码的前 ~1-7 名, 不播就没有。
//  这里的 weight 统一用 CustomPhraseStore.defaultWeight (100),
//  只当个标记, 别指望调它改排名。
//
//  播哪些词 (rig 实测, 干净无学习词库; 排名是补位后的):
//  QQ (77 #1): en_dicts/en.dict.yaml:16469 有词条, 但 t9 的
//    melt_eng 翻译器是注释掉的, 26 键小写 qq 也找不到它——
//    9 键根本没有英文路径, 只能补位。用户点名要的。
//  哼哼/呼呼 (44 #2/#1)、嘻嘻/呜呜 (99 #2/#1)、嗯嗯 (33 #1)、
//  哦哦 (66 #1)、摸摸/喵喵 (66 #4/#2)、拜拜/猜猜/抱抱/啊啊
//  (22 #5/#7/#2/#1)、啦啦/哭哭 (55 #2/#1)、京东 (53 #1)、
//  好吗/好呢 (46 #1/#2)、在哪 (96 #1)、亲亲 (77 #2):
//    都是词典权重真低 (<150k) 又在最短 9 键码下排 30 名开外
//    (如 哭哭 3280 / 55 #2091、汪汪 11100 / 99 #2902、
//    啦啦 5555 / 55 #1666、嗯嗯 9999 / 33 #974) 的日常词,
//    derive 规则只能让它们“找得到”, 排不到前面, 所以补位。
//  设施 (747): derive 规则本可以救它 (she->sh), 但 (e) 组加到
//    第 10 条时, 长句 6269454782674464 脑子里全是你 从 #1 掉到
//    NOT FOUND (poet beam 只有 7 宽, 第 10 个 "sh" 音节挤掉了
//    是 的路径); 所以 she->sh 不补, 设施走这里补位 (747)。
//    它的 26 键码写 "sh s" (不是 "ss"), 这样 t9 码是 747
//    (sh->74, s->7); 写 "ss" 的话 t9 码会变成 77, 747 就不出。
//  不播的: 走走/汪汪 (99 #1346/#2902, 也是低权重日常词, 但
//    99 的顶栏已经有 微信/谢谢/现在, 再播两个会把 微信 挤到
//    第 2 页; 取舍后接受它们留在深处)。
//  29 的 14 个阿字名字 (阿伟/阿星等): 权重低、候选池变大后被挤到
//    3000 名开外, 是深度问题不是机制问题, 名字不值得逐个补位。
//
//  行为 (已下线, 仅留档说明为什么不能播种):
//  seed() 曾在部署/同步/重置时由 RimeContext 调用, 把缺失的内置词
//  写进两个用户数据目录的 custom_phrase.txt, 再由
//  CustomPhraseStore.save() 同步生成 custom_phrase_t9.txt。
//  已存在的词不动; 用户删掉的内置词下次部署会回来 (按词名合并)。
//  这正是回归的根: 种子词编进 custom_phrase.userdb 后 quality ≈ 99,
//  在短码上压过一切, 且忘词/置顶都动不了它。
//  现在: seed() 已删除; 清理走
//  migrateCustomPhrasesRemoveSeededBuiltinsIfNeeded(), 按 (词, 码)
//  精确匹配删残留, 用户自己的短语保留; 清完要点「重新部署」才生效。
//

import Foundation

/// 内置种子词表 (仅作清理清单, 不再播种)。code 是首字母码
/// (设施例外, 见上); weight 只是标记, 不影响排名。
public enum BuiltInCustomPhrases {
  public static let phrases: [CustomPhrase] = [
    CustomPhrase(word: "QQ", code: "qq"),
    CustomPhrase(word: "哼哼", code: "hh"),
    CustomPhrase(word: "呼呼", code: "hh"),
    CustomPhrase(word: "嘻嘻", code: "xx"),
    CustomPhrase(word: "呜呜", code: "ww"),
    CustomPhrase(word: "嗯嗯", code: "ee"),
    CustomPhrase(word: "哦哦", code: "oo"),
    CustomPhrase(word: "摸摸", code: "mm"),
    CustomPhrase(word: "喵喵", code: "mm"),
    CustomPhrase(word: "拜拜", code: "bb"),
    CustomPhrase(word: "猜猜", code: "cc"),
    CustomPhrase(word: "抱抱", code: "bb"),
    CustomPhrase(word: "啊啊", code: "aa"),
    CustomPhrase(word: "啦啦", code: "ll"),
    CustomPhrase(word: "哭哭", code: "kk"),
    CustomPhrase(word: "京东", code: "jd"),
    CustomPhrase(word: "好吗", code: "hm"),
    CustomPhrase(word: "好呢", code: "hn"),
    CustomPhrase(word: "在哪", code: "zn"),
    CustomPhrase(word: "亲亲", code: "qq"),
    CustomPhrase(word: "设施", code: "sh s"),
    // 都得 (33): 词典权重 104790 (dou dei), 改前 33 #29,
    // 通用规则把 33 的候选池撑大后掉到 #187 (出 top-50, 任务里
    // 的 must-not-regress 项), 所以补位 (33 #1-2, 与 嗯嗯 并列顶栏)。
    CustomPhrase(word: "都得", code: "dd"),
  ]

  /// 上游 rime-ice 仓库 custom_phrase.txt 自带的示例条目
  /// (build-100 反馈: 全新安装「个人词库/我的词组」里有一堆
  /// 不是用户加的默认词, 就是这份文件随 rime-ice.zip 解压进
  /// 用户数据目录的)。构建脚本现在把 zip 里的 custom_phrase
  /// 写成空表头, 全新安装为空; 这份清单供已装设备一次性迁移
  /// 清残留 (按 (词, 码) 精确匹配, 用户自己的短语保留;
  /// 用户自己加的同词同码条目无法区分, 会一并清掉)。
  public static let upstreamSamples: [CustomPhrase] = [
    CustomPhrase(word: "噷", code: "hm"),
    CustomPhrase(word: "呣", code: "m"),
    CustomPhrase(word: "呒", code: "m"),
    CustomPhrase(word: "有", code: "u"),
    CustomPhrase(word: "又", code: "u"),
    CustomPhrase(word: "由", code: "u"),
    CustomPhrase(word: "一", code: "i"),
    CustomPhrase(word: "以", code: "i"),
    CustomPhrase(word: "已", code: "i"),
    CustomPhrase(word: "亦", code: "i"),
    CustomPhrase(word: "一个", code: "ig"),
    CustomPhrase(word: "有个", code: "ug"),
    CustomPhrase(word: "是一个", code: "sig"),
    CustomPhrase(word: "有一个", code: "uig"),
    CustomPhrase(word: "有一个", code: "uyig"),
    CustomPhrase(word: "有一个", code: "uyige"),
    CustomPhrase(word: "有没有", code: "umu"),
    CustomPhrase(word: "有没有", code: "umeiu"),
    CustomPhrase(word: "又有", code: "uu"),
    CustomPhrase(word: "又又又", code: "uuu"),
    CustomPhrase(word: "又双叒叕", code: "uuuu"),
    CustomPhrase(word: "go", code: "go"),
    CustomPhrase(word: "Golang", code: "golang"),
    CustomPhrase(word: "Hugo", code: "hugo"),
    CustomPhrase(word: "goto", code: "goto"),
    CustomPhrase(word: "domain", code: "domain"),
    CustomPhrase(word: "TODO", code: "todo"),
    CustomPhrase(word: "Dota", code: "dota"),
    CustomPhrase(word: "main", code: "main"),
    CustomPhrase(word: "Amazon", code: "amazon"),
    CustomPhrase(word: "NASA", code: "nasa"),
    CustomPhrase(word: "gone", code: "gone"),
    CustomPhrase(word: "Go程", code: "gocheng"),
    CustomPhrase(word: "code", code: "code"),
    CustomPhrase(word: "SOHO", code: "soho"),
  ]
}
