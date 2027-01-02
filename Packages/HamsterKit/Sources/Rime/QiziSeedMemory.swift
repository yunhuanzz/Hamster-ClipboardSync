//
//  QiziSeedMemory.swift
//  HamsterKit
//
//  个人种子记忆与抑制项已移除 (Wave 0 / PR-2):
//  不再向任何用户注入开发者个人学习词或抑制词。
//

public enum QiziSeedMemory {
  public static let learned: [(word: String, code: String, pinyin: String?, count: Int)] = []
  public static let suppressed: [(code: String, word: String)] = []
}
