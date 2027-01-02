//
//  QiziT9Bridge.mm
//  QiziT9Bridge
//
//  Thin Objective-C++ bridge directly wrapping qizi::t9::EngineResources and
//  qizi::t9::CompositionSession without any shadow state or reranking.
//

#import "QiziT9Bridge.h"

#include <memory>
#include <string>
#include <vector>

#include "qizi_t9_core.h"

NSErrorDomain const QiziT9BridgeErrorDomain = @"com.qizi.t9.bridge";

@protocol QiziT9DocumentIdentifierProviding <NSObject>
@optional
@property (nonatomic, readonly, copy, nullable) NSUUID *documentIdentifier;
@end

NSUUID * _Nullable QiziT9SafeDocumentIdentifier(id _Nullable proxy) {
  if (!proxy || ![proxy respondsToSelector:@selector(documentIdentifier)]) {
    return nil;
  }
  id<QiziT9DocumentIdentifierProviding> provider = proxy;
  NSUUID *identifier = provider.documentIdentifier;
  return [identifier isKindOfClass:[NSUUID class]] ? identifier : nil;
}

namespace {

static NSString *QiziNSStringFromUTF8(const std::string &s) {
  if (s.empty()) {
    return @"";
  }
  NSString *str = [[NSString alloc] initWithBytes:s.data()
                                           length:s.size()
                                         encoding:NSUTF8StringEncoding];
  return str ?: @"";
}

static std::string QiziStdStringFromNSString(NSString * _Nullable s) {
  if (!s || s.length == 0) {
    return std::string();
  }
  const char *utf8 = s.UTF8String;
  return utf8 ? std::string(utf8) : std::string();
}

static qizi::t9::EngineConfig ToCppConfig(QiziT9EngineConfig * _Nullable cfg) {
  qizi::t9::EngineConfig out{};
  if (!cfg) {
    return out;
  }
  out.fuzzy_flags = static_cast<uint32_t>(cfg.fuzzyFlags);
  out.user_db_mode = cfg.readOnlyIsolated
    ? qizi::t9::UserDbMode::kReadOnlyIsolated
    : qizi::t9::UserDbMode::kReadWrite;
  out.enable_context_bias = cfg.enableContextBias ? true : false;
  out.enable_user_learning = cfg.enableUserLearning ? true : false;
  out.typo.enable_1edit_adj_sub = cfg.enable1EditAdjSub ? true : false;
  out.typo.enable_1edit_omission = cfg.enable1EditOmission ? true : false;
  return out;
}

static NSError *MakeBridgeError(NSInteger code, const std::string &message) {
  NSString *desc = message.empty() ? @"QiziT9Core error" : QiziNSStringFromUTF8(message);
  return [NSError errorWithDomain:QiziT9BridgeErrorDomain
                             code:code
                         userInfo:@{NSLocalizedDescriptionKey: desc}];
}

}  // namespace

@implementation QiziT9EngineConfig

- (instancetype)init {
  self = [super init];
  if (self) {
    _fuzzyFlags = QiziT9FuzzyOptionNone;
    _readOnlyIsolated = NO;
    _enableContextBias = YES;
    _enableUserLearning = YES;
    _enable1EditAdjSub = YES;
    _enable1EditOmission = YES;
  }
  return self;
}

- (id)copyWithZone:(NSZone *)zone {
  QiziT9EngineConfig *copy = [[QiziT9EngineConfig allocWithZone:zone] init];
  copy.fuzzyFlags = self.fuzzyFlags;
  copy.readOnlyIsolated = self.readOnlyIsolated;
  copy.enableContextBias = self.enableContextBias;
  copy.enableUserLearning = self.enableUserLearning;
  copy.enable1EditAdjSub = self.enable1EditAdjSub;
  copy.enable1EditOmission = self.enable1EditOmission;
  return copy;
}

@end

@interface QiziT9Candidate ()
- (instancetype)initWithCpp:(const qizi::t9::Candidate &)cpp;
@end

@implementation QiziT9Candidate

- (instancetype)initWithCpp:(const qizi::t9::Candidate &)cpp {
  self = [super init];
  if (self) {
    _candId = cpp.cand_id;
    _text = QiziNSStringFromUTF8(cpp.text);
    _displayPinyin = QiziNSStringFromUTF8(cpp.display_pinyin);
    _digitStart = cpp.digit_start;
    _digitEnd = cpp.digit_end;
    _charCount = cpp.char_count;
    _bucket = static_cast<QiziT9CandidateBucket>(cpp.bucket);
    _totalScore = cpp.total_score;
    _isFullCover = cpp.is_full_cover ? YES : NO;
    _isFallback = cpp.is_fallback ? YES : NO;
    _usedFuzzy = cpp.used_fuzzy ? YES : NO;
    _used1Edit = cpp.used_1edit ? YES : NO;
    _isPrefixGuaranteed = cpp.is_prefix_guaranteed ? YES : NO;
  }
  return self;
}

@end

@interface QiziT9SyllableChip ()
- (instancetype)initWithCpp:(const qizi::t9::SyllableChip &)cpp;
@end

@implementation QiziT9SyllableChip

- (instancetype)initWithCpp:(const qizi::t9::SyllableChip &)cpp {
  self = [super init];
  if (self) {
    _syllableId = cpp.syllable_id;
    _text = QiziNSStringFromUTF8(cpp.text);
    _digitStart = cpp.digit_start;
    _digitEnd = cpp.digit_end;
    _isLocked = cpp.is_locked ? YES : NO;
  }
  return self;
}

@end

@interface QiziT9PreeditSegment ()
- (instancetype)initWithCpp:(const qizi::t9::PreeditSegment &)cpp;
@end

@implementation QiziT9PreeditSegment

- (instancetype)initWithCpp:(const qizi::t9::PreeditSegment &)cpp {
  self = [super init];
  if (self) {
    _text = QiziNSStringFromUTF8(cpp.text);
    _digitStart = cpp.digit_start;
    _digitEnd = cpp.digit_end;
    _utf16Offset = cpp.utf16_offset;
    _utf16Length = cpp.utf16_length;
    _isLiteralPrefix = cpp.is_literal_prefix ? YES : NO;
    _isConfirmedHanzi = cpp.is_confirmed_hanzi ? YES : NO;
  }
  return self;
}

@end

@interface QiziT9PreeditView ()
- (instancetype)initWithCpp:(const qizi::t9::PreeditView &)cpp;
@end

@implementation QiziT9PreeditView

- (instancetype)initWithCpp:(const qizi::t9::PreeditView &)cpp {
  self = [super init];
  if (self) {
    _fullText = QiziNSStringFromUTF8(cpp.full_text);
    _fullUtf16Len = cpp.full_utf16_len;
    _caretUtf16Pos = cpp.caret_utf16_pos;
    NSMutableArray<QiziT9PreeditSegment *> *segs =
      [NSMutableArray arrayWithCapacity:cpp.segments.size()];
    for (const auto &seg : cpp.segments) {
      [segs addObject:[[QiziT9PreeditSegment alloc] initWithCpp:seg]];
    }
    _segments = [segs copy];
    _clearMarkedText = cpp.clear_marked_text ? YES : NO;
  }
  return self;
}

@end

@interface QiziT9SessionSnapshot ()
- (instancetype)initWithCpp:(const qizi::t9::SessionSnapshot &)cpp;
@end

@implementation QiziT9SessionSnapshot

- (instancetype)initWithCpp:(const qizi::t9::SessionSnapshot &)cpp {
  self = [super init];
  if (self) {
    _revisionId = cpp.revision_id;
    _effect = static_cast<QiziT9ActionEffect>(cpp.effect);
    _state = static_cast<QiziT9InputState>(cpp.state);
    _preedit = [[QiziT9PreeditView alloc] initWithCpp:cpp.preedit];
    _commitText = QiziNSStringFromUTF8(cpp.commit_text);
    _undoDeleteUtf16Len = cpp.undo_delete_utf16_len;
    _userdbRolledBack = cpp.userdb_rolled_back ? YES : NO;

    NSMutableArray<QiziT9SyllableChip *> *chips =
      [NSMutableArray arrayWithCapacity:cpp.left_syllables.size()];
    for (const auto &chip : cpp.left_syllables) {
      [chips addObject:[[QiziT9SyllableChip alloc] initWithCpp:chip]];
    }
    _leftSyllables = [chips copy];

    NSMutableArray<QiziT9Candidate *> *cands =
      [NSMutableArray arrayWithCapacity:cpp.top_candidates.size()];
    for (const auto &cand : cpp.top_candidates) {
      [cands addObject:[[QiziT9Candidate alloc] initWithCpp:cand]];
    }
    _topCandidates = [cands copy];

    _totalCandidates = cpp.total_candidates;
    _decodeCostUs = cpp.decode_cost_us;
    _hitSoftBudget = cpp.hit_soft_budget ? YES : NO;
    _hitHardCutoff = cpp.hit_hard_cutoff ? YES : NO;
  }
  return self;
}

@end

@interface QiziT9EngineResources ()
- (std::shared_ptr<qizi::t9::EngineResources>)cppResources;
@end

@implementation QiziT9EngineResources {
  std::shared_ptr<qizi::t9::EngineResources> _resources;
}

- (instancetype)initWithCppResources:(std::shared_ptr<qizi::t9::EngineResources>)resources {
  self = [super init];
  if (self) {
    _resources = std::move(resources);
  }
  return self;
}

- (std::shared_ptr<qizi::t9::EngineResources>)cppResources {
  return _resources;
}

+ (nullable instancetype)loadWithCoreDictPath:(NSString *)coreDictPath
                             fallbackDictPath:(NSString *)fallbackDictPath
                                    kenlmPath:(NSString *)kenlmPath
                                   userDbPath:(nullable NSString *)userDbPath
                                        error:(NSError * _Nullable * _Nullable)error {
  qizi::t9::ResourcePaths paths{};
  paths.core_dict_path = QiziStdStringFromNSString(coreDictPath);
  paths.fallback_dict_path = QiziStdStringFromNSString(fallbackDictPath);
  paths.kenlm_path = QiziStdStringFromNSString(kenlmPath);
  paths.user_db_path = QiziStdStringFromNSString(userDbPath);

  std::string errMsg;
  auto res = qizi::t9::EngineResources::Load(paths, &errMsg);
  if (!res) {
    if (error) {
      *error = MakeBridgeError(1, errMsg);
    }
    return nil;
  }
  return [[QiziT9EngineResources alloc] initWithCppResources:std::move(res)];
}

- (BOOL)flushAndCloseUserDBAndReturnError:(NSError * _Nullable * _Nullable)error {
  if (!_resources) {
    return YES;
  }
  std::string errMsg;
  const bool ok = _resources->FlushAndCloseUserDB(&errMsg);
  if (!ok && error) {
    *error = MakeBridgeError(2, errMsg);
  }
  return ok ? YES : NO;
}

- (void)trimMemory {
  if (_resources) {
    _resources->TrimMemory();
  }
}

@end

@implementation QiziT9CompositionSession {
  std::unique_ptr<qizi::t9::CompositionSession> _session;
}

- (instancetype)initWithResources:(QiziT9EngineResources *)resources
                           config:(QiziT9EngineConfig *)config {
  self = [super init];
  if (self) {
    _session = std::make_unique<qizi::t9::CompositionSession>(
      [resources cppResources], ToCppConfig(config));
  }
  return self;
}

- (void)updateConfig:(QiziT9EngineConfig *)config {
  _session->UpdateConfig(ToCppConfig(config));
}

- (void)setExternalContext:(NSString *)utf8LeftContext {
  const std::string ctx = QiziStdStringFromNSString(utf8LeftContext);
  _session->SetExternalContext(ctx);
}

- (void)clearUndoHistory {
  _session->ClearUndoHistory();
}

- (QiziT9SessionSnapshot *)pushDigit:(uint8_t)digit {
  const auto snap = _session->PushDigit(static_cast<char>(digit));
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)pushLiteralChar:(uint8_t)asciiChar {
  const auto snap = _session->PushLiteralChar(static_cast<char>(asciiChar));
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)pushSeparator {
  const auto snap = _session->PushSeparator();
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)selectCandidateWithId:(uint32_t)candId
                                      revisionId:(uint64_t)revisionId {
  const auto snap = _session->SelectCandidate(candId, revisionId);
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)toggleSyllableLockAtDigitStart:(uint16_t)digitStart
                                               syllableId:(uint16_t)syllableId {
  const auto snap = _session->ToggleSyllableLock(digitStart, syllableId);
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)backspace {
  const auto snap = _session->Backspace();
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)undoLastCommit {
  const auto snap = _session->UndoLastCommit();
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)reset {
  const auto snap = _session->Reset();
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (QiziT9SessionSnapshot *)forceCommit {
  const auto snap = _session->ForceCommit();
  return [[QiziT9SessionSnapshot alloc] initWithCpp:snap];
}

- (NSArray<QiziT9Candidate *> *)fetchCandidatesWithRevisionId:(uint64_t)revisionId
                                                       offset:(uint32_t)offset
                                                        limit:(uint32_t)limit {
  const auto cands = _session->FetchCandidates(revisionId, offset, limit);
  NSMutableArray<QiziT9Candidate *> *out =
    [NSMutableArray arrayWithCapacity:cands.size()];
  for (const auto &c : cands) {
    [out addObject:[[QiziT9Candidate alloc] initWithCpp:c]];
  }
  return [out copy];
}

- (BOOL)canUndoLastCommit {
  return _session->CanUndoLastCommit() ? YES : NO;
}

- (NSString *)dumpDebugTrace {
  return QiziNSStringFromUTF8(_session->DumpDebugTrace());
}

@end
