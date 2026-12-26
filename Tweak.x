#import <Foundation/Foundation.h>

// 独立偏好键：默认开启；仅显式写入 NO 时关闭（无设置界面）。
static NSString *const kHBEnableCallMuteRingtoneKey = @"hb_call_mute_ringtone";
static NSString *const kHBPrefsSuiteName = @"com.tune.wechatcallmute";

// 打开通话窗口后置 1；屏蔽一次铃声后复位为 0。
static volatile BOOL gHBCallWindowOpened = NO;

static BOOL HBIsCallMuteRingtoneEnabled(void) {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:kHBPrefsSuiteName];
    if (defaults == nil) {
        return YES;
    }
    if ([defaults objectForKey:kHBEnableCallMuteRingtoneKey] == nil) {
        return YES;
    }
    return [defaults boolForKey:kHBEnableCallMuteRingtoneKey];
}

// 微信 8.0.72：通话窗口打开方法位于 VoipUIManager 实例方法。
%hook VoipUIManager

- (void)openAudioWindowWithContext:(id)context {
    gHBCallWindowOpened = YES;
    %orig;
}

- (void)openVideoWindowWithContext:(id)context {
    gHBCallWindowOpened = YES;
    %orig;
}

%end

%hook RingToneAvPlayer

- (void)playAudioFile:(id)file {
    if (gHBCallWindowOpened && HBIsCallMuteRingtoneEnabled()) {
        gHBCallWindowOpened = NO;
        return;
    }
    %orig;
}

- (void)playMusicFile:(id)file {
    if (gHBCallWindowOpened && HBIsCallMuteRingtoneEnabled()) {
        gHBCallWindowOpened = NO;
        return;
    }
    %orig;
}

%end
