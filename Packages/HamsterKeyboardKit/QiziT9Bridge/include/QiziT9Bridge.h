//
//  QiziT9Bridge.h
//  QiziT9Bridge
//
//  Thin synchronous Objective-C++ snapshot bridge over qizi::t9::EngineResources
//  and qizi::t9::CompositionSession. Pure C/ObjC header (no C++ includes).
//  Zero shadow state, zero candidate reranking; callers must serialize all calls
//  on a single thread (@MainActor).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const QiziT9BridgeErrorDomain;

/// Safely reads `documentIdentifier` from a UITextDocumentProxy-like object without
/// triggering Swift's unconditional non-optional UUID bridging crash when UIKit returns nil
/// during early keyboard extension lifecycle (`_willResetDocumentState`).
FOUNDATION_EXPORT NSUUID * _Nullable QiziT9SafeDocumentIdentifier(id _Nullable proxy);

typedef NS_OPTIONS(uint32_t, QiziT9FuzzyOptions) {
  QiziT9FuzzyOptionNone = 0,
  QiziT9FuzzyOptionZZh   NS_SWIFT_NAME(zZh)   = 1u << 0,
  QiziT9FuzzyOptionCCh   NS_SWIFT_NAME(cCh)   = 1u << 1,
  QiziT9FuzzyOptionSSh   NS_SWIFT_NAME(sSh)   = 1u << 2,
  QiziT9FuzzyOptionNL    NS_SWIFT_NAME(nL)    = 1u << 3,
  QiziT9FuzzyOptionFH    NS_SWIFT_NAME(fH)    = 1u << 4,
  QiziT9FuzzyOptionAnAng NS_SWIFT_NAME(anAng) = 1u << 5,
  QiziT9FuzzyOptionEnEng NS_SWIFT_NAME(enEng) = 1u << 6,
  QiziT9FuzzyOptionInIng NS_SWIFT_NAME(inIng) = 1u << 7,
  QiziT9FuzzyOptionRL    NS_SWIFT_NAME(rL)    = 1u << 8,
};

typedef NS_ENUM(uint8_t, QiziT9InputState) {
  QiziT9InputStateIdle          NS_SWIFT_NAME(idle)          = 0,
  QiziT9InputStateShortCode     NS_SWIFT_NAME(shortCode)     = 1,
  QiziT9InputStatePhrase        NS_SWIFT_NAME(phrase)        = 2,
  QiziT9InputStateSentence      NS_SWIFT_NAME(sentence)      = 3,
  QiziT9InputStateLockedOrFuzzy NS_SWIFT_NAME(lockedOrFuzzy) = 4,
};

typedef NS_ENUM(uint8_t, QiziT9CandidateBucket) {
  QiziT9CandidateBucketPrimaryFull  NS_SWIFT_NAME(primaryFull)  = 0,
  QiziT9CandidateBucketAltFull      NS_SWIFT_NAME(altFull)      = 1,
  QiziT9CandidateBucketPrefixAnchor NS_SWIFT_NAME(prefixAnchor) = 2,
  QiziT9CandidateBucketFuzzyOrTypo  NS_SWIFT_NAME(fuzzyOrTypo)  = 3,
  QiziT9CandidateBucketFallbackRare NS_SWIFT_NAME(fallbackRare) = 4,
};

typedef NS_ENUM(uint8_t, QiziT9ActionEffect) {
  QiziT9ActionEffectNone                 NS_SWIFT_NAME(none)                 = 0,
  QiziT9ActionEffectUpdated              NS_SWIFT_NAME(updated)              = 1,
  QiziT9ActionEffectCommitted            NS_SWIFT_NAME(committed)            = 2,
  QiziT9ActionEffectUndoCommitted        NS_SWIFT_NAME(undoCommitted)        = 3,
  QiziT9ActionEffectPassThroughBackspace NS_SWIFT_NAME(passThroughBackspace) = 4,
};

@interface QiziT9EngineConfig : NSObject <NSCopying>

@property (nonatomic, assign) QiziT9FuzzyOptions fuzzyFlags;
@property (nonatomic, assign) BOOL readOnlyIsolated;
@property (nonatomic, assign) BOOL enableContextBias;
@property (nonatomic, assign) BOOL enableUserLearning;
@property (nonatomic, assign) BOOL enable1EditAdjSub;
@property (nonatomic, assign) BOOL enable1EditOmission;

- (instancetype)init NS_DESIGNATED_INITIALIZER;

@end

@interface QiziT9Candidate : NSObject

@property (nonatomic, readonly) uint32_t candId;
@property (nonatomic, copy, readonly) NSString *text;
@property (nonatomic, copy, readonly) NSString *displayPinyin;
@property (nonatomic, readonly) uint16_t digitStart;
@property (nonatomic, readonly) uint16_t digitEnd;
@property (nonatomic, readonly) uint16_t charCount;
@property (nonatomic, readonly) QiziT9CandidateBucket bucket;
@property (nonatomic, readonly) float totalScore;
@property (nonatomic, readonly) BOOL isFullCover;
@property (nonatomic, readonly) BOOL isFallback;
@property (nonatomic, readonly) BOOL usedFuzzy;
@property (nonatomic, readonly) BOOL used1Edit;
@property (nonatomic, readonly) BOOL isPrefixGuaranteed;

- (instancetype)init NS_UNAVAILABLE;

@end

@interface QiziT9SyllableChip : NSObject

@property (nonatomic, readonly) uint16_t syllableId;
@property (nonatomic, copy, readonly) NSString *text;
@property (nonatomic, readonly) uint16_t digitStart;
@property (nonatomic, readonly) uint16_t digitEnd;
@property (nonatomic, readonly) BOOL isLocked;

- (instancetype)init NS_UNAVAILABLE;

@end

@interface QiziT9PreeditSegment : NSObject

@property (nonatomic, copy, readonly) NSString *text;
@property (nonatomic, readonly) uint16_t digitStart;
@property (nonatomic, readonly) uint16_t digitEnd;
@property (nonatomic, readonly) uint16_t utf16Offset;
@property (nonatomic, readonly) uint16_t utf16Length;
@property (nonatomic, readonly) BOOL isLiteralPrefix;
@property (nonatomic, readonly) BOOL isConfirmedHanzi;

- (instancetype)init NS_UNAVAILABLE;

@end

@interface QiziT9PreeditView : NSObject

@property (nonatomic, copy, readonly) NSString *fullText;
@property (nonatomic, readonly) uint32_t fullUtf16Len;
@property (nonatomic, readonly) uint32_t caretUtf16Pos;
@property (nonatomic, copy, readonly) NSArray<QiziT9PreeditSegment *> *segments;
@property (nonatomic, readonly) BOOL clearMarkedText;

- (instancetype)init NS_UNAVAILABLE;

@end

@interface QiziT9SessionSnapshot : NSObject

@property (nonatomic, readonly) uint64_t revisionId;
@property (nonatomic, readonly) QiziT9ActionEffect effect;
@property (nonatomic, readonly) QiziT9InputState state;
@property (nonatomic, strong, readonly) QiziT9PreeditView *preedit;
@property (nonatomic, copy, readonly) NSString *commitText;
@property (nonatomic, readonly) uint32_t undoDeleteUtf16Len;
@property (nonatomic, readonly) BOOL userdbRolledBack;
@property (nonatomic, copy, readonly) NSArray<QiziT9SyllableChip *> *leftSyllables;
@property (nonatomic, copy, readonly) NSArray<QiziT9Candidate *> *topCandidates;
@property (nonatomic, readonly) uint32_t totalCandidates;
@property (nonatomic, readonly) uint32_t decodeCostUs;
@property (nonatomic, readonly) BOOL hitSoftBudget;
@property (nonatomic, readonly) BOOL hitHardCutoff;

- (instancetype)init NS_UNAVAILABLE;

@end

@interface QiziT9EngineResources : NSObject

- (instancetype)init NS_UNAVAILABLE;

+ (nullable instancetype)loadWithCoreDictPath:(NSString *)coreDictPath
                             fallbackDictPath:(NSString *)fallbackDictPath
                                    kenlmPath:(NSString *)kenlmPath
                                   userDbPath:(nullable NSString *)userDbPath
                                        error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(load(coreDictPath:fallbackDictPath:kenlmPath:userDbPath:));

- (BOOL)flushAndCloseUserDBAndReturnError:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(flushAndCloseUserDB());
- (void)trimMemory;

@end

@interface QiziT9CompositionSession : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithResources:(QiziT9EngineResources *)resources
                           config:(QiziT9EngineConfig *)config
    NS_DESIGNATED_INITIALIZER
    NS_SWIFT_NAME(init(resources:config:));

- (void)updateConfig:(QiziT9EngineConfig *)config
    NS_SWIFT_NAME(updateConfig(_:));
- (void)setExternalContext:(NSString *)utf8LeftContext
    NS_SWIFT_NAME(setExternalContext(_:));
- (void)clearUndoHistory;

- (QiziT9SessionSnapshot *)pushDigit:(uint8_t)digit
    NS_SWIFT_NAME(pushDigit(_:));
- (QiziT9SessionSnapshot *)pushLiteralChar:(uint8_t)asciiChar
    NS_SWIFT_NAME(pushLiteralChar(_:));
- (QiziT9SessionSnapshot *)pushSeparator;
- (QiziT9SessionSnapshot *)selectCandidateWithId:(uint32_t)candId
                                      revisionId:(uint64_t)revisionId
    NS_SWIFT_NAME(selectCandidate(candId:revisionId:));
- (QiziT9SessionSnapshot *)toggleSyllableLockAtDigitStart:(uint16_t)digitStart
                                               syllableId:(uint16_t)syllableId
    NS_SWIFT_NAME(toggleSyllableLock(digitStart:syllableId:));
- (QiziT9SessionSnapshot *)backspace;
- (QiziT9SessionSnapshot *)undoLastCommit;
- (QiziT9SessionSnapshot *)reset;
- (QiziT9SessionSnapshot *)forceCommit;

- (NSArray<QiziT9Candidate *> *)fetchCandidatesWithRevisionId:(uint64_t)revisionId
                                                       offset:(uint32_t)offset
                                                        limit:(uint32_t)limit
    NS_SWIFT_NAME(fetchCandidates(revisionId:offset:limit:));

- (BOOL)canUndoLastCommit;
- (NSString *)dumpDebugTrace;

@end

NS_ASSUME_NONNULL_END
