#import "uYouPlus.h"
#import "uYouPatches.h"
#import "UYTMediaKit.h"
#import "DownloadPipeline.h"
#import <AVFoundation/AVFoundation.h>
#import <Photos/Photos.h>
#import <objc/message.h>
#import <objc/runtime.h>

// ---------------------------------------------------------------------------
// UYTLog compat
// ---------------------------------------------------------------------------
#if __has_include("UYTLog.h")
#import "UYTLog.h"
#define UYTPatchInfo(fmt, ...) do { UYTDebugInfo(fmt, ##__VA_ARGS__); HBLogInfo(fmt, ##__VA_ARGS__); } while (0)
#define UYTPatchWarn(fmt, ...) do { UYTDebugWarn(fmt, ##__VA_ARGS__); HBLogWarn(fmt, ##__VA_ARGS__); } while (0)
#define UYTPatchErr(fmt, ...)  do { UYTDebugErr(fmt, ##__VA_ARGS__);  HBLogError(fmt, ##__VA_ARGS__); } while (0)
#else
#define UYTPatchInfo(fmt, ...) HBLogInfo(fmt, ##__VA_ARGS__)
#define UYTPatchWarn(fmt, ...) HBLogWarn(fmt, ##__VA_ARGS__)
#define UYTPatchErr(fmt, ...)  HBLogError(fmt, ##__VA_ARGS__)
#endif

# pragma mark - uYou Patches
// Fixes below carry the issue number they address in the comment above them.

// Shared access group / sideloading utilities
static NSString *uYouAccessGroupIDInternal() {
    NSDictionary *query = [NSDictionary dictionaryWithObjectsAndKeys:
                           (__bridge NSString *)kSecClassGenericPassword, (__bridge NSString *)kSecClass,
                           @"bundleSeedID", kSecAttrAccount,
                           @"", kSecAttrService,
                           (id)kCFBooleanTrue, kSecReturnAttributes,
                           nil];
    CFDictionaryRef result = nil;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
    if (status == errSecItemNotFound) {
        status = SecItemAdd((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
        if (status != errSecSuccess) {
            return nil;
        }
    }
    NSString *accessGroup = [(__bridge NSDictionary *)result objectForKey:(__bridge NSString *)kSecAttrAccessGroup];
    if (accessGroup) {
        NSArray *components = [accessGroup componentsSeparatedByString:@"."];
        if (components.count >= 2) {
            return components[0];
        }
    }
    return accessGroup;
}

static BOOL uYouIsSideStoreInternal() {
    NSString *accessGroup = uYouAccessGroupIDInternal();
    if (accessGroup && ![accessGroup isEqualToString:@""]) {
        NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
        NSString *embeddedProfile = [bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:embeddedProfile]) {
            NSData *profileData = [NSData dataWithContentsOfFile:embeddedProfile];
            if (profileData) {
                NSString *profileString = [[NSString alloc] initWithData:profileData encoding:NSASCIIStringEncoding];
                if ([profileString containsString:@"SideStore"] || [profileString containsString:@"sidestore"]) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

NSString *uYouAccessGroupID() {
    return uYouAccessGroupIDInternal();
}

BOOL uYouIsSideStore() {
    return uYouIsSideStoreInternal();
}

// ============================================================================
// MARK: - Core uYou Fixes
// ============================================================================

%group gYouFixes

// Workaround for qnblackcat/uYouPlus#10 - Prevent crash on nil traitCollection
%hook UIViewController
- (UITraitCollection *)traitCollection {
    @try {
        return %orig;
    } @catch(NSException *e) {
        return [UITraitCollection currentTraitCollection];
    }
}
%end

// Prevent uYou player bar from showing when not playing downloaded media
%hook PlayerManager
- (void)pause {
    if (isnan([self progress]))
        return;
    %orig;
}
%end

// Fix stretched artwork in uYou's player view - https://github.com/MiRO92/uYou-for-YouTube/issues/287
%hook ArtworkImageView
- (id)imageView {
    UIImageView *imageView = %orig;
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    // Make artwork a bit bigger
    UIView *artworkImageView = imageView.superview;
    if (artworkImageView != nil && !artworkImageView.translatesAutoresizingMaskIntoConstraints) {
        [artworkImageView.leftAnchor constraintEqualToAnchor:artworkImageView.superview.leftAnchor constant:16].active = YES;
        [artworkImageView.rightAnchor constraintEqualToAnchor:artworkImageView.superview.rightAnchor constant:-16].active = YES;
    }
    return imageView;
}
%end

// Fix navigation bar showing a lighter grey with default dark mode
// https://github.com/therealFoxster/uYouPlus/commit/8db8197
%hook YTCommonColorPalette
- (UIColor *)brandBackgroundSolid {
    BOOL darkPageStyle = NO;
    if ([self respondsToSelector:@selector(pageStyle)]) {
        darkPageStyle = (self.pageStyle == 1);
    } else {
        darkPageStyle = (UITraitCollection.currentTraitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    }
    return darkPageStyle ? [UIColor colorWithRed:0.05882352941176471 green:0.05882352941176471 blue:0.05882352941176471 alpha:1.0] : %orig;
}
%end

// Fix uYou's appearance not updating if the app is backgrounded
static DownloadsPagerVC *downloadsPagerVC;
static NSUInteger selectedTabIndex;
%hook DownloadsPagerVC
- (id)init {
    downloadsPagerVC = %orig;
    return downloadsPagerVC;
}
- (void)viewPager:(id)viewPager didChangeTabToIndex:(NSUInteger)arg1 fromTabIndex:(NSUInteger)arg2 {
    %orig; selectedTabIndex = arg1;
}
%end
static void refreshUYouAppearance() {
    if (!downloadsPagerVC) return;
    @try {
    [downloadsPagerVC updatePageStyles];
    for (UIViewController *vc in [downloadsPagerVC viewControllers]) {
        if ([vc isKindOfClass:%c(DownloadingVC)]) {
            [(DownloadingVC *)vc updatePageStyles];
            for (UITableViewCell *cell in [(DownloadingVC *)vc tableView].visibleCells)
                if ([cell isKindOfClass:%c(DownloadingCell)])
                    [(DownloadingCell *)cell updatePageStyles];
        }
        else if ([vc isKindOfClass:%c(DownloadedVC)]) {
            [(DownloadedVC *)vc updatePageStyles];
            for (UITableViewCell *cell in [(DownloadedVC *)vc tableView].visibleCells)
                if ([cell isKindOfClass:%c(DownloadedCell)])
                    [(DownloadedCell *)cell updatePageStyles];
        }
    }
    for (UIView *subview in [downloadsPagerVC view].subviews) {
        if ([subview isKindOfClass:[UIScrollView class]]) {
            UIScrollView *tabs = (UIScrollView *)subview;
            NSUInteger i = 0;
            for (UIView *item in tabs.subviews) {
                if ([item isKindOfClass:[UILabel class]]) {
                    UILabel *tabLabel = (UILabel *)item;
                    if (i == selectedTabIndex) {} // Selected tab should be excluded
                    else [tabLabel setTextColor:[UILabel _defaultColor]];
                    i++;
                }
            }
        }
    }
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] refreshUYouAppearance failed: %@", e);
    }
}
%hook UIViewController
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{ refreshUYouAppearance(); });
}
%end

// Prevent uYou's playback from colliding with YouTube's
%hook PlayerVC
- (void)close {
    %orig;
    [[%c(PlayerManager) sharedInstance] setSource:nil];
}
%end
%hook HAMPlayerInternal
- (void)play {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[%c(PlayerManager) sharedInstance] pause];
    });
    %orig;
}
%end

// Temporarily disable uYou's bouncy animation cause it's buggy
%hook SSBouncyButton
- (void)beginShrinkAnimation {}
- (void)beginEnlargeAnimation {}
%end

// uYou's stock dialogs start with "uYou\n"; the recreated Shorts download
// sheet starts with "uYouEnhanced\n" and supplies its own header icon.
static BOOL UYUDialogTitleHasStockUYouHeader(NSString *text) {
    return [text containsString:@"uYou\n"];
}

static NSString *UYUDialogTitleWithExtraSpacing(NSString *text) {
    if (!text.length) return text;
    for (NSString *prefix in @[@"uYouEnhanced\n", @"uYou\n"]) {
        NSString *spaced = [prefix stringByAppendingString:@"\n"];
        if ([text containsString:prefix] && ![text containsString:spaced]) {
            text = [text stringByReplacingOccurrencesOfString:prefix withString:spaced];
        }
    }
    return text;
}

// Fix uYou download dialog image + label spacing
%hook GOODialogView
- (id)imageView {
    UIImageView *imageView = %orig;
    UILabel *dialogTitleLabel = nil;
    @try { dialogTitleLabel = [self valueForKey:@"titleLabel"]; } @catch (NSException *e) {}
    if (UYUDialogTitleHasStockUYouHeader(dialogTitleLabel.text)) {
        // Load icon_clipped.png from uYouBundle.bundle
        NSString *bundlePath = [[NSBundle mainBundle] pathForResource:@"uYouBundle" ofType:@"bundle"];
        NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
        NSString *iconPath = [bundle pathForResource:@"icon_clipped" ofType:@"png"];
        UIImage *icon = [UIImage imageWithContentsOfFile:iconPath];
        [imageView setImage:icon];
        // Resize image to 30x30
        CGSize size = CGSizeMake(30, 30);
        UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
        [icon drawInRect:CGRectMake(0, 0, size.width, size.height)];
        UIImage *resizedImage = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        [imageView setImage:resizedImage];
    }
    return imageView;
}
// Increase space between uYou label and video title
- (id)titleLabel {
    UILabel *titleLabel = %orig;
    NSString *text = UYUDialogTitleWithExtraSpacing(titleLabel.text);
    if (![text isEqualToString:titleLabel.text]) {
        [titleLabel setText:text];
    }
    return titleLabel;
}
%end

// uYou's speed label between - and + was empty: its button is 26 pt wide but
// YouTube keeps 16 pt of padding on each side, so no room is left for text
// like "1.5x". Make the button wider than its circle by that padding.
%hook YTTransportControlsButtonView
- (void)layoutSubviews {
    %orig;
    UIView *overlay = self.superview;
    if (![overlay respondsToSelector:@selector(resetPlaybackRateButtonView)]) return;
    if (((id (*)(id, SEL))objc_msgSend)(overlay, @selector(resetPlaybackRateButtonView)) != self) return;
    if (![self respondsToSelector:@selector(button)]) return;
    UIButton *button = ((id (*)(id, SEL))objc_msgSend)(self, @selector(button));
    if (![button isKindOfClass:[UIButton class]] || CGRectIsEmpty(self.bounds)) return;
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.7;
    button.frame = CGRectInset(self.bounds, -16, 0);
}
%end

%end // gYouFixes

// --- Issue #87: Fix "Save Thumbnail to Camera Roll" crash ---
// uYou's stock implementation can pass a non-CGImage object to Photos on
// modern iOS and crash. Never call the original. Rebuild the image using the
// same thumbnail source pipeline used by downloads.
static NSString *UYUTrimmedString(id value) {
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length ? trimmed : nil;
}

static NSString *UYUVideoIDFromDownloadItem(id item) {
    if (!item) return nil;
    @try {
        NSString *vid = UYUTrimmedString([item valueForKey:@"videoID"]);
        if (vid.length) return vid;
        id uYouItem = [item valueForKey:@"uYouItem"];
        vid = UYUTrimmedString([uYouItem valueForKey:@"videoID"]);
        if (vid.length) return vid;
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSString *UYUDownloadsDirectory(void) {
    static NSString *dir = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
        dir = [docs stringByAppendingPathComponent:@"uYouDownloads"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return dir;
}

static NSData *UYUImageDataFromDownloads(id downloads, NSString *videoID) {
    if (!downloads || !videoID.length) return nil;
    SEL sel = NSSelectorFromString(@"imageForVideoID:");
    if (![downloads respondsToSelector:sel]) return nil;
    @try {
        id value = ((id (*)(id, SEL, id))objc_msgSend)(downloads, sel, videoID);
        if ([value isKindOfClass:[NSData class]]) return (NSData *)value;
        if ([value isKindOfClass:[UIImage class]]) return UIImagePNGRepresentation((UIImage *)value);
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSData *UYULocalThumbnailDataForVideoID(NSString *videoID) {
    if (!videoID.length) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = [UYUDownloadsDirectory() stringByAppendingPathComponent:videoID];
    for (NSString *ext in @[@"jpg", @"jpeg", @"png", @"webp"]) {
        NSString *path = [base stringByAppendingPathExtension:ext];
        if ([fm fileExistsAtPath:path]) {
            NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
            if (data.length) return data;
        }
    }
    return nil;
}

static NSString *UYUCurrentVideoID(void) {
    @try {
        id pm = [%c(PlayerManager) respondsToSelector:@selector(sharedInstance)] ? [%c(PlayerManager) sharedInstance] : nil;
        NSString *vid = UYUTrimmedString([pm valueForKey:@"playerID"]);
        if (vid.length) return vid;
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSString *UYUThumbnailURLStringForVideoID(NSString *videoID) {
    NSString *vid = UYUTrimmedString(videoID);
    if (!vid.length) return nil;
    NSString *encoded = [vid stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]] ?: vid;
    // hqdefault is broadly available and is the same family download pipeline uses.
    return [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/hqdefault.jpg", encoded];
}

static NSData *UYUFetchThumbnailDataForVideoID(NSString *videoID) {
    NSString *urlString = UYUThumbnailURLStringForVideoID(videoID);
    NSURL *url = urlString.length ? [NSURL URLWithString:urlString] : nil;
    if (!url) return nil;

    dispatch_semaphore_t sema = dispatch_semaphore_create(0);
    __block NSData *result = nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 15.0;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error && [data isKindOfClass:[NSData class]] && data.length > 0) {
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
            if (status >= 200 && status < 300) result = data;
        }
        dispatch_semaphore_signal(sema);
    }] resume];
    dispatch_semaphore_wait(sema, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(16 * NSEC_PER_SEC)));
    return result;
}

static UIImage *UYUThumbnailImageForSave(id sourceItem) {
    NSString *videoID = UYUVideoIDFromDownloadItem(sourceItem) ?: UYUCurrentVideoID();
    NSData *data = nil;

    @try {
        id downloads = [%c(DownloadsManager) respondsToSelector:@selector(sharedInstance)] ? [%c(DownloadsManager) sharedInstance] : nil;
        data = UYUImageDataFromDownloads(downloads, videoID);
    } @catch (__unused NSException *e) {}

    if (!data.length) data = UYULocalThumbnailDataForVideoID(videoID);
    if (!data.length) data = UYUFetchThumbnailDataForVideoID(videoID);
    if (!data.length) return nil;

    UIImage *image = [UIImage imageWithData:data];
    if (!image.CGImage) return nil;
    return image;
}

static void UYUShowThumbnailSaveHUD(BOOL success, BOOL denied) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *title = success ? LOC(@"DONE") : LOC(@"ERROR");
        NSString *message = nil;
        if (success) {
            message = LOC(@"PHOTO_SAVED");
            if (![message isKindOfClass:[NSString class]] || message.length == 0 || [message isEqualToString:@"PHOTO_SAVED"]) {
                message = @"Saved to Photos.";
            }
        } else if (denied) {
            message = LOC(@"NO_PHOTO_ACCESS");
            if (![message isKindOfClass:[NSString class]] || message.length == 0 || [message isEqualToString:@"NO_PHOTO_ACCESS"]) {
                message = @"Photos access is required to save thumbnails.";
            }
        } else {
            message = @"Could not save thumbnail.";
        }

        UIWindow *window = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) { window = w; break; }
            }
            if (window) break;
        }
        if (!window) window = UIApplication.sharedApplication.keyWindow;
        UIViewController *top = window.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        if (!top) return;

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"OK") style:UIAlertActionStyleDefault handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
}

static void UYUSaveThumbnailImageToPhotos(UIImage *image) {
    if (!image) {
        UYUShowThumbnailSaveHUD(NO, NO);
        return;
    }

    void (^saveBlock)(void) = ^{
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:image];
        } completionHandler:^(BOOL success, NSError *error) {
            if (!success) {
                UYTDebugWarn(@"[uYouPlus] thumbnail save failed: %@", error.localizedDescription ?: error);
            }
            UYUShowThumbnailSaveHUD(success, NO);
        }];
    };

    if (@available(iOS 14, *)) {
        PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
        if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) {
            saveBlock();
            return;
        }
        if (status == PHAuthorizationStatusNotDetermined) {
            [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus newStatus) {
                if (newStatus == PHAuthorizationStatusAuthorized || newStatus == PHAuthorizationStatusLimited) {
                    saveBlock();
                } else {
                    UYUShowThumbnailSaveHUD(NO, YES);
                }
            }];
            return;
        }
        UYUShowThumbnailSaveHUD(NO, YES);
        return;
    }

    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatus];
    if (status == PHAuthorizationStatusAuthorized) {
        saveBlock();
    } else if (status == PHAuthorizationStatusNotDetermined) {
        [PHPhotoLibrary requestAuthorization:^(PHAuthorizationStatus newStatus) {
            if (newStatus == PHAuthorizationStatusAuthorized) saveBlock();
            else UYUShowThumbnailSaveHUD(NO, YES);
        }];
    } else {
        UYUShowThumbnailSaveHUD(NO, YES);
    }
}

static void UYUSaveThumbnailForItem(id item) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @try {
            UIImage *image = UYUThumbnailImageForSave(item);
            if (!image) {
                UYTDebugWarn(@"[uYouPlus] no thumbnail image available for save");
                UYUShowThumbnailSaveHUD(NO, NO);
                return;
            }
            UYUSaveThumbnailImageToPhotos(image);
        } @catch (NSException *e) {
            UYTDebugWarn(@"[uYouPlus] thumbnail save exception: %@", e);
            UYUShowThumbnailSaveHUD(NO, NO);
        }
    });
}

%group gYouThumbnailFixes

%hook DownloadsManager
- (void)savePhoto:(id)item {
    UYTDebugInfo(@"[uYouPlus] savePhoto: using safe thumbnail pipeline");
    UYUSaveThumbnailForItem(item);
}
- (void)saveThumbnail:(id)item {
    UYTDebugInfo(@"[uYouPlus] saveThumbnail: using safe thumbnail pipeline");
    UYUSaveThumbnailForItem(item);
}
- (void)saveThumbnailToCameraRoll:(id)item {
    UYTDebugInfo(@"[uYouPlus] saveThumbnailToCameraRoll: using safe thumbnail pipeline");
    UYUSaveThumbnailForItem(item);
}
- (void)savePhotoToCameraRollWithImage:(UIImage *)image {
    // Never call original; source object may not be a real CGImage-backed UIImage.
    UYTDebugInfo(@"[uYouPlus] savePhotoToCameraRollWithImage: rerouted to safe thumbnail pipeline");
    UYUSaveThumbnailForItem(nil);
}
%end

// uYou 3.0.4's DownloadsManager has none of the methods above. Its "Save
// Thumbnail to Camera Roll" calls UIImageWriteToSavedPhotosAlbum() with
// cell.metadata[@"image"], which is the thumbnail's file path (an NSString).
// UIKit hands that to this instance method, where Photos sends it -CGImage and
// the app aborts. Load the image from the path before Photos sees it.
%hook PHPhotoLibrary
- (void)legacySaveImageToCameraRoll:(id)image
                   completionTarget:(id)target
                 completionSelector:(SEL)selector
                        contextInfo:(void *)contextInfo {
    if ([image isKindOfClass:[UIImage class]]) {
        %orig;
        return;
    }
    UIImage *loaded = nil;
    if ([image isKindOfClass:[NSString class]]) {
        loaded = [UIImage imageWithContentsOfFile:(NSString *)image];
    } else if ([image isKindOfClass:[NSURL class]]) {
        loaded = [UIImage imageWithContentsOfFile:[(NSURL *)image path]];
    } else if ([image isKindOfClass:[NSData class]]) {
        loaded = [UIImage imageWithData:(NSData *)image];
    }
    if (!loaded.CGImage) {
        UYTDebugWarn(@"[uYouPlus] legacySaveImageToCameraRoll: no image in %@", NSStringFromClass([image class]));
        return;
    }
    UYTDebugInfo(@"[uYouPlus] legacySaveImageToCameraRoll: loaded %@ from its file", NSStringFromClass([image class]));
    %orig(loaded, target, selector, contextInfo);
}
%end
%end // gYouThumbnailFixes

// Fix uYou varispeed controller fallback.
%group gVarispeedFallbackFix
%hook YTPlayerViewController
- (id)varispeedController {
    id controller = %orig;
    if (controller == nil && [self respondsToSelector:@selector(overlayManager)]) {
        @try {
            id overlayManager = [self overlayManager];
            if (overlayManager && [overlayManager respondsToSelector:@selector(varispeedController)])
                controller = [overlayManager varispeedController];
        } @catch (NSException *e) {
            UYTPatchWarn(@"[uYouPatches] varispeedController fallback failed: %@", e);
        }
    }
    return controller;
}
%end
%end // gVarispeedFallbackFix

// uYou Download Fixes (#948, #70, #520, #241, #814, #813, #735)

%group gYouDownloadFixes

// --- Background Download Session Support (#70, #159) ---
%hook DownloadsManager
- (void)setupURLSessionConfiguration {
    %orig;
}
%end

// --- Prevent Idle Timer During Downloads (#813) ---
static BOOL uYouDownloadIsActive = NO;
static NSInteger uYouActiveDownloadCount = 0;

// --- WebM Audio Format Fix (#771, #465, #814) ---
static BOOL uYouConvertWebmAudioToM4a(NSString *webmPath, NSString *m4aPath) {
    if (!webmPath || !m4aPath) return NO;

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:webmPath]) return NO;
    if ([webmPath isEqualToString:m4aPath]) return NO;

    if (!UYTFFConvertWebmAudioToM4a(webmPath, m4aPath)) {
        UYTPatchWarn(@"[uYouPatches] WebM to M4A conversion failed: %@", webmPath);
        return NO;
    }

    AVURLAsset *check = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:m4aPath] options:nil];
    AVAssetTrack *audioTrack = [[check tracksWithMediaType:AVMediaTypeAudio] firstObject];
    unsigned long long fileSize = [[fm attributesOfItemAtPath:m4aPath error:nil] fileSize];
    if (audioTrack && CMTimeCompare(check.duration, kCMTimeZero) > 0) {
        UYTPatchInfo(@"[uYouPatches] WebM->M4A conversion succeeded: %@ (%llu bytes, %.1fs)",
                     m4aPath, fileSize, CMTimeGetSeconds(check.duration));
        return YES;
    }
    UYTPatchWarn(@"[uYouPatches] WebM->M4A output exists but has no valid audio track/duration: %@", m4aPath);
    [fm removeItemAtPath:m4aPath error:nil];
    return NO;
}

// Point uYouItem's tmpAudioPath at the converted m4a via audioFormat (#1010:
// tmpAudioPath has no setter, so KVC on it throws NSUnknownKeyException).
static BOOL UYTPointItemAtConvertedAudio(id uyouItem, NSString *webmPath, NSString *m4aPath) {
    @try {
        [uyouItem setValue:@"m4a" forKey:@"audioFormat"];
        NSString *now = [uyouItem valueForKey:@"tmpAudioPath"];
        if (![now isEqualToString:m4aPath]) {
            UYTPatchWarn(@"[uYouPatches] tmpAudioPath is %@ after conversion, expected %@", now, m4aPath);
            return NO;
        }
        [[NSFileManager defaultManager] removeItemAtPath:webmPath error:nil];
        UYTPatchInfo(@"[uYouPatches] item now points at converted audio %@", m4aPath);
        return YES;
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] could not point item at converted audio: %@", e);
        return NO;
    }
}

// Post-conversion check: is the item's audio still WebM? If yes, calling
// %orig would hang forever inside AVAssetExportSession (it never completes
// an mp4+webm merge and never throws), so callers must skip the merge.
// Content-sniffed via magic bytes (UYTFileLooksLikeWebm) rather than by
// extension alone, so a lying file name cannot walk into the hang.
static BOOL UYTAudioStillWebm(id item) {
    @try {
        uYouItem *uyouItem = [item valueForKey:@"uYouItem"];
        if (!uyouItem) return NO;
        NSString *audioPath = [uyouItem valueForKey:@"tmpAudioPath"] ?: [uyouItem valueForKey:@"cachedAudioPath"];
        if (!audioPath) return NO;
        return UYTFileLooksLikeWebm(audioPath);
    } @catch (NSException *e) {
        return NO;
    }
}

// The audio leg is allowed to be empty when a download failed or was cancelled.
// Running ffmpeg over a 0-byte file cannot succeed, so callers finalize the
// video instead of waiting for a conversion that will never produce audio.
static NSString *UYTAudioPathForItem(id item) {
    @try {
        uYouItem *uyouItem = [item valueForKey:@"uYouItem"];
        if (!uyouItem) return nil;
        NSString *audioPath = [uyouItem valueForKey:@"tmpAudioPath"];
        if (!audioPath.length) audioPath = [uyouItem valueForKey:@"cachedAudioPath"];
        return audioPath;
    } @catch (NSException *e) {
        return nil;
    }
}

static BOOL UYTAudioLegHasBytes(id item) {
    NSString *audioPath = UYTAudioPathForItem(item);
    if (!audioPath.length) return NO;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:audioPath error:nil];
    return attrs && [attrs fileSize] > 0;
}

// AVAssetExportSession merges into a silent mp4 when the audio leg is empty;
// detect that case up front so the result is a muxed file rather than a stall.
static void UYTFallbackToVideoOnly(id item);

static BOOL UYTFinalizeWithoutMerge(id item, NSString *reason) {
    UYTPatchWarn(@"[uYouPatches] %@ - finalizing without merge", reason ?: @"audio leg unusable");
    UYTFallbackToVideoOnly(item);
    return YES;
}

static BOOL UYTFileHasAudioTrack(NSString *path) {
    if (!path.length) return NO;
    @try {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
        return [[asset tracksWithMediaType:AVMediaTypeAudio] count] > 0;
    } @catch (NSException *e) {
        return NO;
    }
}

// A completion candidate must be a real, non-empty, natively playable file.
// Zero-byte legs and raw WebM must never be presented as a finished download
// (#997/#1024: "Completed" with null audio / 0-byte media).
static BOOL UYTUsableFinalFile(NSString *path) {
    if (!path.length) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDirectory] || isDirectory) return NO;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
    if (!attrs || [attrs fileSize] <= 0) return NO;
    return !UYTFileLooksLikeWebm(path);
}

// Finish the download gracefully instead of hanging. Prefers our pipeline's
// muxed mp4 (video+audio) when available; otherwise falls back to uYou's
// cached video-only stream.
static void UYTFallbackToVideoOnly(id item) {
    @try {
        uYouItem *uyouItem = [item valueForKey:@"uYouItem"];
        if (!uyouItem) return;
        NSString *filePath = [uyouItem filePath];
        if (!filePath) return;

        NSString *src = nil;
        BOOL usedMuxed = NO;
        NSString *vid = nil;
        if ([uyouItem respondsToSelector:@selector(videoID)]) {
            vid = [uyouItem valueForKey:@"videoID"];
        }
        NSFileManager *fm = [NSFileManager defaultManager];

        // 1) Preferred: a completed pipeline file. uYou and our pipeline use
        // different folders across versions, so check every known location.
        if (vid.length) {
            NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) lastObject];
            NSArray<NSString *> *relativeCandidates = @[
                [NSString stringWithFormat:@"uYou/Downloaded/%@.mp4", vid],
                [NSString stringWithFormat:@"uYouDownloads/%@.mp4", vid],
                [NSString stringWithFormat:@"Downloaded/%@.mp4", vid],
            ];
            for (NSString *relative in relativeCandidates) {
                NSString *candidate = [docs stringByAppendingPathComponent:relative];
                if (UYTUsableFinalFile(candidate)) {
                    src = candidate;
                    usedMuxed = YES;
                    break;
                }
            }
        }
        // 2) Otherwise: uYou's cached video-only stream (silent, but playable).
        NSString *cachedVideoPath = [uyouItem cachedVideoPath];
        if (!src && cachedVideoPath && [fm fileExistsAtPath:cachedVideoPath]) src = cachedVideoPath;
        // 3) The video-only leg file of THIS item (…_Video.mp4 already on disk).
        @try {
            NSString *itemPath = [item respondsToSelector:@selector(filePath)] ? [item filePath] : nil;
            if (!src && itemPath.length &&
                [itemPath.pathExtension.lowercaseString isEqualToString:@"mp4"] &&
                [itemPath rangeOfString:@"_Video"].location != NSNotFound &&
                [fm fileExistsAtPath:itemPath]) {
                src = itemPath;
            }
        } @catch (NSException *e) {}

        if (src && UYTUsableFinalFile(src)) {
            BOOL sourceHasAudio = UYTFileHasAudioTrack(src);
            BOOL alreadyInPlace = [[src stringByStandardizingPath]
                isEqualToString:[filePath stringByStandardizingPath]];
            BOOL ok = alreadyInPlace;
            if (!alreadyInPlace) {
                if ([fm fileExistsAtPath:filePath]) [fm removeItemAtPath:filePath error:nil];
                NSError *err = nil;
                ok = [fm moveItemAtPath:src toPath:filePath error:&err];
                if (!ok) ok = [fm copyItemAtPath:src toPath:filePath error:&err];
            }
            if (ok && UYTUsableFinalFile(filePath)) {
                UYTPatchWarn(@"[uYouPatches] Completed without merge (%@): %@",
                             sourceHasAudio ? @"muxed stream keeps audio" :
                                              (usedMuxed ? @"pipeline file" : @"video-only stream"),
                             filePath);
            } else {
                UYTPatchErr(@"[uYouPatches] no-merge fallback produced an unusable file: %@", filePath);
            }
        } else {
            UYTPatchErr(@"[uYouPatches] no-merge fallback found no usable candidate for %@", vid ?: @"unknown video");
        }
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] no-merge fallback failed: %@", e);
    }
}

// AVAssetExportSession silent-hang family (#452/#241/#520/#830/#676).
static void UYTArmStallWatchdog(id item, NSTimeInterval seconds) {
    __weak id weakItem = item;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        id strongItem = weakItem;
        if (!strongItem) return;
        @try {
            uYouItem *ui = [strongItem valueForKey:@"uYouItem"];
            if (!ui) return;
            NSString *filePath = [ui filePath];
            if (!filePath.length) return;

            NSFileManager *fm = [NSFileManager defaultManager];

            BOOL finished = NO;
            if ([ui respondsToSelector:@selector(isDownloadFinished)]) {
                finished = [ui isDownloadFinished];
            }
            if (!finished) {
                NSDictionary *attrs = [fm attributesOfItemAtPath:filePath error:nil];
                finished = (attrs && [attrs fileSize] > 0);
            }
            if (finished) return; // completed normally

            UYTPatchWarn(@"[uYouPatches] download stalled >%.0fs - forcing completion", seconds);

            NSMutableArray<NSString *> *candidates = [NSMutableArray array];
            NSString *vid = nil;
            if ([ui respondsToSelector:@selector(videoID)]) vid = [ui valueForKey:@"videoID"];
            if (vid.length) {
                NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) lastObject];
                for (NSString *relative in @[
                    [NSString stringWithFormat:@"uYou/Downloaded/%@.mp4", vid],
                    [NSString stringWithFormat:@"uYouDownloads/%@.mp4", vid],
                    [NSString stringWithFormat:@"Downloaded/%@.mp4", vid],
                ]) {
                    [candidates addObject:[docs stringByAppendingPathComponent:relative]];
                }
            }
            // Converted/downloaded audio (skip raw webm - unplayable natively)
            for (NSString *key in @[@"tmpAudioPath", @"cachedAudioPath"]) {
                NSString *p = [ui valueForKey:key];
                if (p.length && ![p.pathExtension.lowercaseString isEqualToString:@"webm"]) [candidates addObject:p];
            }
            NSString *cv = [ui cachedVideoPath];
            if (cv.length) [candidates addObject:cv];
            // The video-only leg of THIS item (…_Video.mp4 already on disk).
            @try {
                NSString *itemPath = [strongItem respondsToSelector:@selector(filePath)] ? [strongItem filePath] : nil;
                if (itemPath.length &&
                    [itemPath.pathExtension.lowercaseString isEqualToString:@"mp4"] &&
                    [itemPath rangeOfString:@"_Video"].location != NSNotFound &&
                    [fm fileExistsAtPath:itemPath]) {
                    [candidates addObject:itemPath];
                }
            } @catch (NSException *e) {}

            for (NSString *cand in candidates) {
                if (!UYTUsableFinalFile(cand)) continue;
                BOOL ok = [[cand stringByStandardizingPath]
                    isEqualToString:[filePath stringByStandardizingPath]];
                if (!ok) {
                    if ([fm fileExistsAtPath:filePath]) [fm removeItemAtPath:filePath error:nil];
                    ok = [fm moveItemAtPath:cand toPath:filePath error:nil];
                    if (!ok) ok = [fm copyItemAtPath:cand toPath:filePath error:nil];
                }
                if (ok && UYTUsableFinalFile(filePath)) {
                    UYTPatchWarn(@"[uYouPatches] forced completion via %@", cand);
                    // Mimic uYou's native completion: it posts download/conversion
                    // notifications so cells + lists refresh. Object = the item.
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [[NSNotificationCenter defaultCenter]
                            postNotificationName:@"downloadDidCompleteNotification" object:strongItem];
                        [[NSNotificationCenter defaultCenter]
                            postNotificationName:@"conversionDidCompleteNotification" object:strongItem];
                    });
                    return;
                }
            }
            // No playable candidate: never report success (#997/#1024).
            UYTPatchErr(@"[uYouPatches] stalled download has no usable file - refusing to mark Completed: %@", filePath);
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:@"uYouDownloadMetadataFailed" object:strongItem];
            });
        } @catch (NSException *e) {}
    });
}

%hook DownloadsManager
- (void)getLinksLocallyPlayerItem:(id)item videoID:(id)videoID sourceView:(id)sourceView isShorts:(BOOL)isShorts {
    // Modern Shorts (YouTube 21.x) no longer exposes the 2023 player-item layout
    // this legacy path walks. The Shorts button now seeds the pipeline directly
    // and calls startDownloadWithRequestItem:info:, so never re-enter the old
    // Shorts link builder and crash on the modern controller.
    if (isShorts) {
        UYTPatchInfo(@"[uYouPatches] ignoring legacy Shorts link builder for %@", videoID);
        return;
    }
    // Prefetch working stream URLs (#1010): setRemoteURL: in DownloadPipeline.xm
    // swaps any broken URL for the resolved one. Best case fixes the HTTP 400
    // dead end; worst case uYou keeps its own URL.
    if (videoID) {
        @try {
            NSString *vid = [NSString stringWithFormat:@"%@", videoID];
            if (vid.length) UYTRefreshResolvedURLsForVideo(vid);
        } @catch (NSException *e) {
            UYTPatchWarn(@"[uYouPatches] resolved-URL refresh failed: %@", e);
        }
    }
    %orig;
    uYouActiveDownloadCount++;
    if (!uYouDownloadIsActive) {
        uYouDownloadIsActive = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[UIApplication sharedApplication] setIdleTimerDisabled:YES];
        });
    }
}
%end

// --- uYou's own converter ("Conversion failed with code %d") ---
// uYou.dylib's bundled old MobileFFmpeg can't decode webm/opus, so log calls
// so a report shows what the converter was handed before it fails with rc != 0.
%hook DownloadsManager
- (int)convertVideo:(id)video toAudio:(id)audio {
    @try {
        NSString *videoDesc = video ? [NSString stringWithFormat:@"%@ (%@)", NSStringFromClass([video class]), video] : @"(nil)";
        NSString *audioDesc = audio ? [NSString stringWithFormat:@"%@ (%@)", NSStringFromClass([audio class]), audio] : @"(nil)";
        UYTPatchInfo(@"[uYouPatches] convertVideo:toAudio: called video=%@ audio=%@", videoDesc, audioDesc);
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] convertVideo:toAudio: arg description failed: %@", e);
    }
    int rc = %orig;
    @try {
        UYTPatchInfo(@"[uYouPatches] convertVideo:toAudio: rc=%d", rc);
    } @catch (NSException *e) {}
    return rc;
}
%end

// --- Format Detection Fallback (#735, #814, #520) ---
%hook uYouItem
- (BOOL)isMP4 {
    BOOL origResult = %orig;
    if (origResult) return YES;

    NSString *typeAndQuality = [self valueForKey:@"typeAndQuality"];
    if (!typeAndQuality) {
        typeAndQuality = self.qualityLabel;
    }

    if (typeAndQuality) {
        NSString *lower = [typeAndQuality lowercaseString];
        if ([lower containsString:@"audio"] ||
            [lower containsString:@"mp4a"] ||
            [lower containsString:@"mp4v"] ||
            [lower containsString:@"mp4"] ||
            [lower containsString:@"avc1"] ||
            [lower containsString:@"video/mp4"]) {
            return YES;
        }
    }

    NSString *filePath = self.filePath;
    if (filePath) {
        return [[filePath pathExtension] isEqualToString:@"mp4"];
    }

    return NO;
}
%end

// --- Metadata Attachment Exception Handling (#1010, #241, #814, #771, #947) ---
// AddMetadata can throw on corrupt/webm audio; convert to m4a first, point the
// item at it via audioFormat (#1010), skip the merge if still WebM, watchdog it.
%hook DownloadsManager
- (void)addMetadataToAudioForDownloadItem:(id)item {
    @try {
        id ui = [item valueForKey:@"uYouItem"];
        UYTDebugInfo(@"[uYouPatches] addMetadata entered file=%@ audio=%@",
                     [item valueForKey:@"filePath"],
                     ui ? [ui valueForKey:@"tmpAudioPath"] : nil);
    } @catch (NSException *e) {}
    if (!UYTAudioLegHasBytes(item)) {
        UYTFinalizeWithoutMerge(item, @"audio leg is empty/missing");
        return;
    }
    // Pre-fix: convert webm audio to m4a if needed (#771, #465, #1010)
    @try {
        uYouItem *uyouItem = [item valueForKey:@"uYouItem"];
        if (uyouItem) {
            NSString *audioPath = [uyouItem valueForKey:@"tmpAudioPath"];
            if (!audioPath) audioPath = [uyouItem valueForKey:@"cachedAudioPath"];
            if (audioPath && [[audioPath pathExtension] isEqualToString:@"webm"]) {
                NSString *m4aPath = [[audioPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"m4a"];
                if (uYouConvertWebmAudioToM4a(audioPath, m4aPath)) {
                    UYTPointItemAtConvertedAudio(uyouItem, audioPath, m4aPath);
                }
            }
        }
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] WebM pre-conversion in addMetadata failed: %@", e);
    }

    // Anti-hang guard: %orig would sit inside AVAssetExportSession forever
    // if the audio is still WebM - finish without metadata instead.
    if (UYTAudioStillWebm(item)) {
        UYTPatchWarn(@"[uYouPatches] Audio still WebM after conversion - skipping merge to avoid infinite hang");
        UYTFallbackToVideoOnly(item);
        return;
    }

    UYTArmStallWatchdog(item, 30.0);
    @try {
        %orig;
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] addMetadataToAudio failed: %@ for item: %@", e, item);
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"uYouDownloadMetadataFailed" object:nil];
        });
    }
}
%end

// --- Audio/Video Merge with WebM Audio Fix (#1010, #241, #771, #465, #814) ---
// AVAssetExportSession can't merge mp4 + webm (hangs forever); convert to m4a,
// point the item at it via audioFormat, skip if still WebM, watchdog it.
%hook DownloadsManager
- (void)mergeAudioWithMP4VideoForDownloadItem:(id)item {
    @try {
        id ui = [item valueForKey:@"uYouItem"];
        UYTDebugInfo(@"[uYouPatches] mergeMP4 entered file=%@ audio=%@ video=%@",
                     [item valueForKey:@"filePath"],
                     ui ? [ui valueForKey:@"tmpAudioPath"] : nil,
                     ui ? [ui valueForKey:@"tmpVideoPath"] : nil);
    } @catch (NSException *e) {}
    if (!UYTAudioLegHasBytes(item)) {
        UYTFinalizeWithoutMerge(item, @"audio leg is empty/missing");
        return;
    }
    // Pre-fix: convert webm audio to m4a before the merge (#771, #465, #1010)
    @try {
        uYouItem *uyouItem = [item valueForKey:@"uYouItem"];
        if (uyouItem) {
            NSString *audioPath = [uyouItem valueForKey:@"tmpAudioPath"];
            if (!audioPath) audioPath = [uyouItem valueForKey:@"cachedAudioPath"];
            if (audioPath && [[audioPath pathExtension] isEqualToString:@"webm"]) {
                NSString *m4aPath = [[audioPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"m4a"];
                if (uYouConvertWebmAudioToM4a(audioPath, m4aPath)) {
                    if (UYTPointItemAtConvertedAudio(uyouItem, audioPath, m4aPath)) {
                        UYTPatchInfo(@"[uYouPatches] Converted webm audio to m4a for merge: %@", m4aPath);
                    }
                } else {
                    UYTPatchWarn(@"[uYouPatches] WebM to M4A conversion failed, merge may hang: %@", audioPath);
                }
            }
        }
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] WebM pre-conversion in mergeMP4 failed: %@", e);
    }

    // Anti-hang (#452/#520/#830 family): if the audio is still WebM the merge
    // would sit at "Converting 0%" forever - finish video-only instead.
    if (UYTAudioStillWebm(item)) {
        UYTPatchWarn(@"[uYouPatches] Audio still WebM after conversion - skipping merge to avoid infinite hang");
        UYTFallbackToVideoOnly(item);
        return;
    }

    // Generic stall watchdog (covers non-webm hangs too).
    UYTArmStallWatchdog(item, 45.0);

    @try {
        %orig;
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] mergeAudioWithMP4Video failed: %@ for item: %@", e, item);
        // Fall back: use the video file as-is (without merged audio)
        @try {
            uYouItem *uyouItem2 = [item valueForKey:@"uYouItem"];
            if (uyouItem2) {
                NSString *cachedVideoPath = [uyouItem2 cachedVideoPath];
                NSString *filePath = [uyouItem2 filePath];
                if (cachedVideoPath && filePath) {
                    NSFileManager *fm = [NSFileManager defaultManager];
                    if ([fm fileExistsAtPath:cachedVideoPath]) {
                        [fm moveItemAtPath:cachedVideoPath toPath:filePath error:nil];
                    }
                }
            }
        } @catch (NSException *innerE) {
            UYTPatchWarn(@"[uYouPatches] Fallback merge recovery also failed: %@", innerE);
        }
    }
}

- (void)mergeAudioWithVideoForDownloadItem:(id)item {
    @try {
        id ui = [item valueForKey:@"uYouItem"];
        UYTDebugInfo(@"[uYouPatches] mergeAV entered file=%@ audio=%@ video=%@",
                     [item valueForKey:@"filePath"],
                     ui ? [ui valueForKey:@"tmpAudioPath"] : nil,
                     ui ? [ui valueForKey:@"tmpVideoPath"] : nil);
    } @catch (NSException *e) {}
    if (!UYTAudioLegHasBytes(item)) {
        UYTFinalizeWithoutMerge(item, @"audio leg is empty/missing");
        return;
    }
    // Pre-fix: convert webm audio to m4a before the merge (#771, #465, #1010)
    @try {
        uYouItem *uyouItem = [item valueForKey:@"uYouItem"];
        if (uyouItem) {
            NSString *audioPath = [uyouItem valueForKey:@"tmpAudioPath"];
            if (!audioPath) audioPath = [uyouItem valueForKey:@"cachedAudioPath"];
            if (audioPath && [[audioPath pathExtension] isEqualToString:@"webm"]) {
                NSString *m4aPath = [[audioPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"m4a"];
                if (uYouConvertWebmAudioToM4a(audioPath, m4aPath)) {
                    if (UYTPointItemAtConvertedAudio(uyouItem, audioPath, m4aPath)) {
                        UYTPatchInfo(@"[uYouPatches] Converted webm audio to m4a for merge: %@", m4aPath);
                    }
                } else {
                    UYTPatchWarn(@"[uYouPatches] WebM to M4A conversion failed, merge may hang: %@", audioPath);
                }
            }
        }
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] WebM pre-conversion in mergeAudio failed: %@", e);
    }

    // Anti-hang guard (same as above) for the generic audio+video merge path.
    if (UYTAudioStillWebm(item)) {
        UYTPatchWarn(@"[uYouPatches] Audio still WebM after conversion - skipping merge to avoid infinite hang");
        UYTFallbackToVideoOnly(item);
        return;
    }

    // Generic stall watchdog.
    UYTArmStallWatchdog(item, 45.0);

    @try {
        %orig;
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] mergeAudioWithVideo failed: %@ for item: %@", e, item);
        @try {
            uYouItem *uyouItem2 = [item valueForKey:@"uYouItem"];
            if (uyouItem2) {
                NSString *cachedVideoPath = [uyouItem2 cachedVideoPath];
                NSString *filePath = [uyouItem2 filePath];
                if (cachedVideoPath && filePath) {
                    NSFileManager *fm = [NSFileManager defaultManager];
                    if ([fm fileExistsAtPath:cachedVideoPath]) {
                        [fm moveItemAtPath:cachedVideoPath toPath:filePath error:nil];
                    }
                }
            }
        } @catch (NSException *innerE) {
            UYTPatchWarn(@"[uYouPatches] Fallback merge recovery also failed: %@", innerE);
        }
    }
}
%end

// --- File Access / Entitlement Error Recovery (#520, #241, #735) ---
%hook NSFileManager
- (BOOL)moveItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError **)error {
    BOOL result = %orig;

    if (!result && error && *error) {
        if ([*error code] == NSFileWriteNoPermissionError ||
            [*error code] == NSFileWriteFileExistsError ||
            [*error domain] == NSPOSIXErrorDomain) {

            NSString *docsDir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) lastObject];
            NSString *fallbackName = [dstPath lastPathComponent];
            NSString *fallbackPath = [docsDir stringByAppendingPathComponent:@"uYouDownloads"];
            fallbackPath = [fallbackPath stringByAppendingPathComponent:fallbackName];

            [[NSFileManager defaultManager] createDirectoryAtPath:[fallbackPath stringByDeletingLastPathComponent]
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:nil];

            NSError *fallbackError = nil;
            result = [self moveItemAtPath:srcPath toPath:fallbackPath error:&fallbackError];
            if (result) {
                UYTPatchInfo(@"[uYouPatches] File moved to Documents fallback: %@", fallbackPath);
            } else {
                result = [self copyItemAtPath:srcPath toPath:fallbackPath error:&fallbackError];
                if (result) {
                    UYTPatchInfo(@"[uYouPatches] File copied to Documents fallback: %@", fallbackPath);
                }
            }
        }
    }

    return result;
}

- (BOOL)copyItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError **)error {
    NSString *dstDir = [dstPath stringByDeletingLastPathComponent];
    if (![[NSFileManager defaultManager] fileExistsAtPath:dstDir]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:dstDir
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:nil];
    }
    return %orig;
}
%end

// --- Idle Timer Restore on App Background (#813) ---
%hook YTAppDelegate
- (void)applicationDidEnterBackground:(UIApplication *)application {
    if (uYouDownloadIsActive) {
        uYouDownloadIsActive = NO;
        uYouActiveDownloadCount = 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[UIApplication sharedApplication] setIdleTimerDisabled:NO];
        });
    }
    %orig;
}
%end

%end // gYouDownloadFixes

// --- Speed overlay / auto-fullscreen regressions (#795, #681, #917, #956) ---
// Persistent playback rate storage
static float uYouSavedPlaybackRate = 0.0f;

@protocol UYTPlaybackRateModelLike <NSObject>
@optional
- (float)effectivePlaybackRate;
- (float)activeRate;
- (float)rate;
@end

static NSString *const kUYTSpeedDidChangeNotification = @"UYTSpeedDidChangeNotification";

// Canonical speed steps (same table YouSpeed's "More playback rates" uses).
static const float kUYTSpeedSteps[] = {0.25f, 0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 1.75f, 2.0f, 2.25f, 2.5f, 2.75f, 3.0f, 3.5f, 4.0f, 4.5f, 5.0f};
#define UYT_SPEED_STEP_COUNT ((int)(sizeof(kUYTSpeedSteps) / sizeof(kUYTSpeedSteps[0])))
static const float kUYTMinRate = 0.25f;
static const float kUYTMaxRate = 5.0f;

// Set while one of uYou's own speed buttons (-, reset, +) is handled, so a
// pick of 1x there counts as the user's choice like in the native menu (#956).
static BOOL gUYTSpeedButtonPressed = NO;
// Set while a rate is applied on purpose (buttons, native sheet, YouSpeed), so
// the "keep saved speed" guards never fight an explicit choice (incl. 1x).
static BOOL gUYTSpeedApplying = NO;

// Multi-speed (0.25x-5.0x) is on by default and carried entirely by this
// file's own hooks (no dependency on YouSpeed). Only an explicit YSMS=NO
// switches it off. YSMS is deliberately NOT registered as a default: that would
// make YouSpeed install its own non-%orig MLHAMQueuePlayer -setRate:.
static BOOL UYTMultiSpeedEnabled(void) {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:@"YSMS"];
    if (value && [value respondsToSelector:@selector(boolValue)]) return [value boolValue];
    return YES;
}

static float UYTMaxAllowedRate(void) {
    return UYTMultiSpeedEnabled() ? kUYTMaxRate : 2.0f;
}

static void UYTSavePlaybackRate(float rate, BOOL allowNormalRate) {
    if (rate <= 0.0f) return;
    if (!allowNormalRate && rate == 1.0f) return;
    uYouSavedPlaybackRate = rate;
    [[NSUserDefaults standardUserDefaults] setFloat:rate forKey:@"uYouSavedPlaybackRate"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// Only updates button label text; observers must never call setPlaybackRate:.
static void UYTPostSpeedChanged(float rate) {
    if (rate <= 0.0f) return;
    [[NSNotificationCenter defaultCenter] postNotificationName:kUYTSpeedDidChangeNotification
                                                        object:nil
                                                      userInfo:@{@"rate": @(rate)}];
}

static float UYTRateFromModel(id<UYTPlaybackRateModelLike> model) {
    if (!model) return 0.0f;
    @try {
        if ([model respondsToSelector:@selector(effectivePlaybackRate)]) {
            return [model effectivePlaybackRate];
        }
        if ([model respondsToSelector:@selector(activeRate)]) {
            return [model activeRate];
        }
        if ([model respondsToSelector:@selector(rate)]) {
            return [model rate];
        }
    } @catch (NSException *e) {}
    return 0.0f;
}

static float UYTHAMPlayerInternalRate(id player) {
    if (!player) return 0.0f;
    if ([player respondsToSelector:@selector(rate)]) {
        return [(HAMPlayerInternal *)player rate];
    }
    Ivar rateIvar = class_getInstanceVariable([player class], "_rate");
    if (rateIvar) {
        return *(const float *)((const char *)(__bridge const void *)player + ivar_getOffset(rateIvar));
    }
    return 0.0f;
}

static BOOL UYTIsMainVideoPlayer(id playerVC) {
    if (!playerVC) return NO;
    @try {
        if ([playerVC respondsToSelector:@selector(contentVideoPlayerOverlay)]) {
            id overlay = [playerVC valueForKey:@"contentVideoPlayerOverlay"];
            Class mainOverlayClass = %c(YTMainAppVideoPlayerOverlayViewController);
            if (overlay && mainOverlayClass && ![overlay isKindOfClass:mainOverlayClass]) {
                return NO;
            }
        }
    } @catch (NSException *e) {}
    return YES;
}

// --- Speed helpers -----------------------------------------------------------

// Object-returning getter or object ivar, never throws. Also tries "_key".
static id UYTSafeObjectExact(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try {
        SEL sel = NSSelectorFromString(key);
        if ([obj respondsToSelector:sel]) {
            NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
            if (sig && sig.numberOfArguments == 2 && sig.methodReturnType[0] == '@') {
                return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
            }
            return nil;
        }
        Ivar iv = class_getInstanceVariable([obj class], key.UTF8String);
        if (iv) {
            const char *enc = ivar_getTypeEncoding(iv);
            if (enc && enc[0] == '@') return object_getIvar(obj, iv);
        }
    } @catch (NSException *e) {}
    return nil;
}

static id UYTSafeObject(id obj, NSString *key) {
    id value = UYTSafeObjectExact(obj, key);
    if (value) return value;
    if (key.length && ![key hasPrefix:@"_"]) return UYTSafeObjectExact(obj, [@"_" stringByAppendingString:key]);
    return nil;
}

// Calls a float/double-returning getter (optionally with one object arg).
static float UYTCallRateGetter(id obj, SEL sel, id arg, BOOL hasArg) {
    if (!obj || ![obj respondsToSelector:sel]) return 0.0f;
    @try {
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != (hasArg ? 3 : 2)) return 0.0f;
        char type = sig.methodReturnType[0];
        if (type == 'f') {
            return hasArg ? ((float (*)(id, SEL, id))objc_msgSend)(obj, sel, arg)
                          : ((float (*)(id, SEL))objc_msgSend)(obj, sel);
        }
        if (type == 'd') {
            return (float)(hasArg ? ((double (*)(id, SEL, id))objc_msgSend)(obj, sel, arg)
                                  : ((double (*)(id, SEL))objc_msgSend)(obj, sel));
        }
    } @catch (NSException *e) {}
    return 0.0f;
}

static NSString *UYTFormatPlaybackRate(float rate) {
    // stringWithFormat: uses the C locale (always '.'), no locale handling needed.
    NSString *text = [NSString stringWithFormat:@"%.2f", rate];
    if ([text containsString:@"."]) {
        while ([text hasSuffix:@"0"]) text = [text substringToIndex:text.length - 1];
        if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    }
    return [text stringByAppendingString:@"x"];
}

// Next (direction > 0) or previous (direction < 0) step, clamped to the range.
static float UYTNextSpeedStep(float current, int direction) {
    const float eps = 0.01f;
    float maxRate = UYTMaxAllowedRate();
    float result = current;
    if (direction > 0) {
        result = maxRate;
        for (int i = 0; i < UYT_SPEED_STEP_COUNT; i++) {
            if (kUYTSpeedSteps[i] > current + eps) { result = kUYTSpeedSteps[i]; break; }
        }
    } else if (direction < 0) {
        result = kUYTMinRate;
        for (int i = UYT_SPEED_STEP_COUNT - 1; i >= 0; i--) {
            if (kUYTSpeedSteps[i] < current - eps) { result = kUYTSpeedSteps[i]; break; }
        }
    }
    return MIN(MAX(result, kUYTMinRate), maxRate);
}

static NSArray<NSString *> *UYTDelegateKeys(void) {
    return @[@"eventsDelegate", @"_eventsDelegate", @"delegate", @"_delegate"];
}

static BOOL UYTIsOverlayManager(id obj) {
    if (!obj) return NO;
    Class managerClass = %c(YTPlayerOverlayManager);
    if (managerClass && [obj isKindOfClass:managerClass]) return YES;
    Class playerVCClass = %c(YTPlayerViewController);
    if (playerVCClass && [obj isKindOfClass:playerVCClass]) return NO;
    return [obj respondsToSelector:@selector(varispeedSwitchController:didSelectRate:)];
}

// overlay (YTMainAppControlsOverlayView) -> _eventsDelegate = overlay VC.
static id UYTDirectOverlayVC(id overlay) {
    Class overlayVCClass = %c(YTMainAppVideoPlayerOverlayViewController);
    if (!overlay || !overlayVCClass) return nil;
    if ([overlay isKindOfClass:overlayVCClass]) return overlay;
    for (NSString *key in UYTDelegateKeys()) {
        id candidate = UYTSafeObject(overlay, key);
        if (candidate && [candidate isKindOfClass:overlayVCClass]) return candidate;
    }
    return nil;
}

static id UYTResolvePlayerVC(id overlay) {
    Class playerVCClass = %c(YTPlayerViewController);
    if (!overlay || !playerVCClass) return nil;
    if ([overlay isKindOfClass:playerVCClass]) return overlay;
    // Main chain: eventsDelegate/_eventsDelegate/_delegate -> overlay VC -> delegate.
    id overlayVC = UYTDirectOverlayVC(overlay);
    if (overlayVC) {
        NSMutableArray<NSString *> *keys = [UYTDelegateKeys() mutableCopy];
        [keys addObject:@"playerViewController"];
        for (NSString *key in keys) {
            id candidate = UYTSafeObject(overlayVC, key);
            if (!candidate) continue;
            if ([candidate isKindOfClass:playerVCClass]) return candidate;
            id nested = UYTSafeObject(candidate, @"playerViewController");
            if (nested && [nested isKindOfClass:playerVCClass]) return nested;
        }
    }
    // Compatibility probes.
    NSMutableArray<NSString *> *probe = [@[@"playerViewController", @"firstAvailableUIViewController"] mutableCopy];
    [probe addObjectsFromArray:UYTDelegateKeys()];
    for (NSString *key in probe) {
        id candidate = UYTSafeObject(overlay, key);
        if (!candidate) continue;
        if ([candidate isKindOfClass:playerVCClass]) return candidate;
        id nested = UYTSafeObject(candidate, @"playerViewController");
        if (nested && [nested isKindOfClass:playerVCClass]) return nested;
    }
    return nil;
}

static id UYTResolveOverlayVC(id overlay) {
    Class overlayVCClass = %c(YTMainAppVideoPlayerOverlayViewController);
    if (!overlay || !overlayVCClass) return nil;
    id direct = UYTDirectOverlayVC(overlay);
    if (direct) return direct;
    id playerVC = UYTResolvePlayerVC(overlay);
    id vc = UYTSafeObject(playerVC, @"contentVideoPlayerOverlay");
    if (vc && [vc isKindOfClass:overlayVCClass]) return vc;
    return nil;
}

static id UYTResolveOverlayManager(id overlay) {
    if (!overlay) return nil;
    if (UYTIsOverlayManager(overlay)) return overlay;
    id overlayVC = UYTDirectOverlayVC(overlay);
    if (overlayVC) {
        for (NSString *key in UYTDelegateKeys()) {
            id candidate = UYTSafeObject(overlayVC, key);
            if (UYTIsOverlayManager(candidate)) return candidate;
        }
        id manager = UYTSafeObject(overlayVC, @"overlayManager");
        if (UYTIsOverlayManager(manager)) return manager;
    }
    id manager = UYTSafeObject(overlay, @"overlayManager");
    if (UYTIsOverlayManager(manager)) return manager;
    for (NSString *key in UYTDelegateKeys()) {
        id candidate = UYTSafeObject(overlay, key);
        if (UYTIsOverlayManager(candidate)) return candidate;
    }
    manager = UYTSafeObject(UYTResolvePlayerVC(overlay), @"overlayManager");
    if (UYTIsOverlayManager(manager)) return manager;
    return nil;
}

// Real active rate from authoritative sources only; 0 when none answers
// (never the saved rate, so +/- never step from a stale base).
static float UYTCurrentActiveRate(id overlay) {
    SEL forController = NSSelectorFromString(@"currentPlaybackRateForVarispeedSwitchController:");
    SEL plain = @selector(currentPlaybackRate);
    id manager = UYTResolveOverlayManager(overlay);
    id playerVC = UYTResolvePlayerVC(overlay);
    id overlayVC = UYTResolveOverlayVC(overlay);
    id controller = UYTSafeObject(manager, @"varispeedController") ?: UYTSafeObject(playerVC, @"varispeedController");
    float rate = UYTCallRateGetter(manager, forController, controller, YES);
    if (rate <= 0.0f) rate = UYTCallRateGetter(playerVC, forController, controller, YES);
    if (rate <= 0.0f) rate = UYTCallRateGetter(overlayVC, plain, nil, NO);
    if (rate <= 0.0f) rate = UYTCallRateGetter(playerVC, plain, nil, NO);
    if (rate <= 0.0f) rate = UYTCallRateGetter(overlay, plain, nil, NO);
    return rate > 0.0f ? rate : 0.0f;
}

static void UYTUpdateResetSpeedButtonTitle(id overlay, float rate) {
    if (!overlay || rate <= 0.0f) return;
    __weak id weakOverlay = overlay;
    void (^update)(void) = ^{
        id strongOverlay = weakOverlay;
        if (!strongOverlay) return;
        id buttonView = UYTSafeObject(strongOverlay, @"resetPlaybackRateButtonView");
        id button = UYTSafeObject(buttonView, @"button");
        if ([button isKindOfClass:[UIButton class]]) {
            [(UIButton *)button setTitle:UYTFormatPlaybackRate(rate) forState:UIControlStateNormal];
        }
    };
    if ([NSThread isMainThread]) update(); else dispatch_async(dispatch_get_main_queue(), update);
}

// Applies a rate the way the native speed sheet would. Returns YES only when a
// real target was reached and its authoritative getter does not contradict the
// request; label/notification are updated only then.
static BOOL UYTApplyPlaybackRate(id overlay, float rate) {
    if (rate <= 0.0f) return NO;
    rate = MIN(MAX(rate, kUYTMinRate), UYTMaxAllowedRate());
    BOOL previous = gUYTSpeedApplying;
    BOOL success = NO;
    gUYTSpeedApplying = YES;
    @try {
        id manager = UYTResolveOverlayManager(overlay);
        id playerVC = UYTResolvePlayerVC(overlay);
        id overlayVC = UYTResolveOverlayVC(overlay);
        id controller = UYTSafeObject(manager, @"varispeedController") ?: UYTSafeObject(playerVC, @"varispeedController");
        SEL didSelect = @selector(varispeedSwitchController:didSelectRate:);
        SEL setRate = @selector(setPlaybackRate:);
        BOOL dispatched = NO;
        BOOL usedPlayerSetter = NO;
        if (manager && [manager respondsToSelector:didSelect]) {
            ((void (*)(id, SEL, id, float))objc_msgSend)(manager, didSelect, controller, rate);
            dispatched = YES;
        } else if (playerVC && [playerVC respondsToSelector:didSelect]) {
            ((void (*)(id, SEL, id, float))objc_msgSend)(playerVC, didSelect, controller, rate);
            dispatched = YES;
        } else if (overlayVC && [overlayVC respondsToSelector:setRate]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(overlayVC, setRate, (CGFloat)rate);
            dispatched = YES;
        } else if (playerVC && [playerVC respondsToSelector:setRate]) {
            ((void (*)(id, SEL, float))objc_msgSend)(playerVC, setRate, rate);
            dispatched = YES;
            usedPlayerSetter = YES;
        }
        if (dispatched) {
            SEL forController = NSSelectorFromString(@"currentPlaybackRateForVarispeedSwitchController:");
            SEL plain = @selector(currentPlaybackRate);
            float (^readApplied)(void) = ^float{
                float r = UYTCallRateGetter(manager, forController, controller, YES);
                if (r <= 0.0f) r = UYTCallRateGetter(playerVC, forController, controller, YES);
                if (r <= 0.0f) r = UYTCallRateGetter(overlayVC, plain, nil, NO);
                if (r <= 0.0f) r = UYTCallRateGetter(playerVC, plain, nil, NO);
                return r;
            };
            float appliedRate = readApplied();
            if (!usedPlayerSetter && appliedRate > 0.0f && fabsf(appliedRate - rate) > 0.01f &&
                [playerVC respondsToSelector:setRate]) {
                ((void (*)(id, SEL, float))objc_msgSend)(playerVC, setRate, rate);
                appliedRate = readApplied();
            }
            success = (appliedRate > 0.0f && fabsf(appliedRate - rate) <= 0.01f);
        }
        if (success) UYTSavePlaybackRate(rate, YES);
    } @catch (NSException *e) {
        success = NO;
        UYTPatchWarn(@"[uYouPatches] Failed to apply playback rate: %@", e);
    } @finally {
        gUYTSpeedApplying = previous;
    }
    if (!success) return NO;
    UYTUpdateResetSpeedButtonTitle(overlay, rate);
    UYTPostSpeedChanged(rate);
    return YES;
}

// direction: -1 = slower, 0 = back to 1x, +1 = faster.
// Returns NO when nothing real could be done so the caller falls back to %orig.
static BOOL UYTHandleSpeedButton(id overlay, int direction) {
    @try {
        float target = 1.0f;
        if (direction != 0) {
            float current = UYTCurrentActiveRate(overlay);
            if (current <= 0.0f) return NO;
            target = UYTNextSpeedStep(current, direction);
        }
        if (!UYTApplyPlaybackRate(overlay, target)) return NO;
        UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [haptic prepare];
        [haptic impactOccurred];
        return YES;
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] Speed button failed: %@", e);
    }
    return NO;
}

// --- Multi-speed (0.25x - 5.0x) ----------------------------------------------

static void UYTInstallSpeedOptions(id controller) {
    if (!controller || !UYTMultiSpeedEnabled()) return;
    Class optionClass = objc_getClass("YTVarispeedSwitchControllerOption");
    if (!optionClass || ![optionClass instancesRespondToSelector:@selector(initWithTitle:rate:)]) return;
    @try {
        id current = [controller valueForKey:@"_options"];
        float maxRate = 0.0f;
        if ([current isKindOfClass:[NSArray class]]) {
            for (id option in (NSArray *)current) {
                @try { maxRate = MAX(maxRate, [[option valueForKey:@"rate"] floatValue]); } @catch (NSException *e) {}
            }
        }
        if (maxRate >= 4.99f) return;
        NSMutableArray *options = [NSMutableArray arrayWithCapacity:UYT_SPEED_STEP_COUNT];
        for (int i = 0; i < UYT_SPEED_STEP_COUNT; i++) {
            NSString *title = [NSString stringWithFormat:@"%.2fx", kUYTSpeedSteps[i]];
            id option = ((id (*)(id, SEL, id, float))objc_msgSend)([optionClass alloc], @selector(initWithTitle:rate:), title, kUYTSpeedSteps[i]);
            if (option) [options addObject:option];
        }
        [controller setValue:[options copy] forKey:@"_options"];
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] Failed to install speed options: %@", e);
    }
}

static float UYTMaxRateIMP(id self, SEL _cmd) { return kUYTMaxRate; }
static int UYTGranularMaxRateIMP(id self, SEL _cmd) { return (int)(kUYTMaxRate * 100.0f); }

static NSString *UYTStrippedTypes(const char *types) {
    NSMutableString *out = [NSMutableString string];
    for (const char *c = types; c && *c; c++) {
        if (*c >= '0' && *c <= '9') continue;
        [out appendFormat:@"%c", *c];
    }
    return out;
}

// Adds the method when the class lacks it (a plain %hook would be a no-op),
// replaces it in place only when the class itself implements it with the same
// type encoding. Never mutates a superclass implementation.
static void UYTSetMethodIMP(const char *className, SEL sel, IMP imp, const char *types, BOOL addIfMissing) {
    Class cls = objc_getClass(className);
    if (!cls) return;
    Method own = NULL;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) { own = methods[i]; break; }
    }
    if (own) {
        const char *enc = method_getTypeEncoding(own);
        BOOL matches = enc && [UYTStrippedTypes(enc) isEqualToString:UYTStrippedTypes(types)];
        if (matches) method_setImplementation(own, imp);
        free(methods);
        return;
    }
    free(methods);
    Method inherited = class_getInstanceMethod(cls, sel);
    if (!addIfMissing) return;
    if (inherited) {
        const char *enc = method_getTypeEncoding(inherited);
        if (!enc || ![UYTStrippedTypes(enc) isEqualToString:UYTStrippedTypes(types)]) return;
    }
    // Added on this class only (GPBMessage subclasses resolve nothing later).
    class_addMethod(cls, sel, imp, types);
}

static void UYTInstallMaxRateOverrides(void) {
    UYTSetMethodIMP("YTIPlayerHotConfig", @selector(maximumPlaybackRate), (IMP)UYTMaxRateIMP, "f@:", YES);
    UYTSetMethodIMP("YTIGranularVariableSpeedConfig", @selector(maximumPlaybackRate), (IMP)UYTGranularMaxRateIMP, "i@:", YES);
    UYTSetMethodIMP("MLAVPlayer", @selector(maximumSupportedPlaybackRate), (IMP)UYTMaxRateIMP, "f@:", NO);
}

%group gUYTVarispeedOptions
%hook YTVarispeedSwitchController
- (id)init {
    self = %orig;
    UYTInstallSpeedOptions(self);
    return self;
}
%end
%end // gUYTVarispeedOptions

%group gUYTVarispeedOptionsImpl
%hook YTVarispeedSwitchControllerImpl
- (id)init {
    self = %orig;
    UYTInstallSpeedOptions(self);
    return self;
}
%end
%end // gUYTVarispeedOptionsImpl

static BOOL UYTCallBoolGetter(id obj, SEL sel, BOOL *out) {
    if (!obj || ![obj respondsToSelector:sel]) return NO;
    NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2) return NO;
    char t = sig.methodReturnType[0];
    if (t != 'B' && t != 'c') return NO;
    *out = ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
    return YES;
}

// Writes _rate and calls -internalSetRate. With onlyIfDiffers, only when the
// stored rate is off the target. Returns YES when it could do the write.
static BOOL UYTForceQueueRate(id player, float rate, BOOL onlyIfDiffers) {
    Ivar rateIvar = class_getInstanceVariable([player class], "_rate");
    const char *enc = rateIvar ? ivar_getTypeEncoding(rateIvar) : NULL;
    SEL internalSet = NSSelectorFromString(@"internalSetRate");
    if (!rateIvar || !enc || enc[0] != 'f' || ![player respondsToSelector:internalSet]) return NO;
    float *rateSlot = (float *)((char *)(__bridge void *)player + ivar_getOffset(rateIvar));
    if (onlyIfDiffers && fabsf(*rateSlot - rate) <= 0.01f) return YES;
    *rateSlot = rate;
    ((void (*)(id, SEL))objc_msgSend)(player, internalSet);
    return YES;
}

// Rates above 2x (and a nil playerItem.config) must not be dropped here.
// Installed from a main-queue block so it ends up outermost, above YouSpeed.
%group gUYTQueuePlayerRate
%hook MLHAMQueuePlayer
- (void)setRate:(float)newRate {
    if (newRate <= 0.0f) {
        %orig(newRate);
        return;
    }
    float clamped = MIN(MAX(newRate, kUYTMinRate), UYTMaxAllowedRate());
    id config = nil;
    BOOL pegged = NO;
    BOOL peggedKnown = NO;
    @try {
        id item = UYTSafeObject(self, @"currentPlayerItem");
        if (!item) item = UYTSafeObject(UYTSafeObject(self, @"_currentSegment"), @"playerItem");
        config = UYTSafeObject(item, @"config");
        BOOL allowed = YES;
        if (config && UYTCallBoolGetter(config, NSSelectorFromString(@"varispeedAllowed"), &allowed) && !allowed) {
            return; // video forbids varispeed
        }
        BOOL flag = NO;
        if (item && (UYTCallBoolGetter(item, NSSelectorFromString(@"peggedToLive"), &flag) ||
                     UYTCallBoolGetter(item, NSSelectorFromString(@"isPeggedToLive"), &flag))) {
            pegged = flag;
            peggedKnown = YES;
        }
        if (pegged && clamped > 1.0f) clamped = 1.0f;
    } @catch (NSException *e) {
        UYTPatchWarn(@"[uYouPatches] MLHAMQueuePlayer setRate probe failed: %@", e);
    }
    if (config) {
        %orig(clamped);
        // Only restore when an inner layer truncated a legitimate VOD speed
        // (e.g. >2x clamped to 2x). Never undo an original live/policy 1.0x clamp.
        if (peggedKnown && !pegged && clamped > 2.0f) {
            @try {
                Ivar rateIvar = class_getInstanceVariable([self class], "_rate");
                const char *enc = rateIvar ? ivar_getTypeEncoding(rateIvar) : NULL;
                if (rateIvar && enc && enc[0] == 'f') {
                    float afterRate = *(const float *)((const char *)(__bridge const void *)self + ivar_getOffset(rateIvar));
                    if (afterRate > 1.01f && afterRate < clamped - 0.01f) {
                        UYTForceQueueRate(self, clamped, YES);
                    }
                }
            } @catch (NSException *e) {}
        }
        return;
    }
    BOOL forced = NO;
    @try { forced = UYTForceQueueRate(self, clamped, NO); } @catch (NSException *e) {}
    if (!forced) %orig(clamped);
}
%end
%end // gUYTQueuePlayerRate

// --- Keep the saved speed across videos, never fight explicit choices --------

// Prevent Speed Reset During Video Transitions (#681)
%group gYouSpeedOverlayVC
%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPlaybackRate:(CGFloat)rate {
    %orig(rate);
    // Explicit picks (incl. 1x) are saved; system resets to 1.0 are not.
    UYTSavePlaybackRate((float)rate, gUYTSpeedButtonPressed || gUYTSpeedApplying);
    BOOL explicitChange = gUYTSpeedButtonPressed || gUYTSpeedApplying;
    if (rate > 0.0 && (explicitChange || rate != 1.0 || uYouSavedPlaybackRate <= 0.0f || uYouSavedPlaybackRate == 1.0f)) {
        UYTPostSpeedChanged((float)rate);
    }
}
%end
%end // gYouSpeedOverlayVC

// Enforce Speed on Player VC Level (#681, #795)
%group gYouSpeedPlayerVC
%hook YTPlayerViewController
- (void)setPlaybackRate:(float)rate {
    BOOL explicitChange = gUYTSpeedButtonPressed || gUYTSpeedApplying;
    if (explicitChange) {
        UYTSavePlaybackRate(rate, YES);
    } else if (rate == 1.0f && uYouSavedPlaybackRate > 0.0f && uYouSavedPlaybackRate != 1.0f && UYTIsMainVideoPlayer(self)) {
        // uYou resets every new video to 1x. Keep the saved speed, then set it
        // once more from the top so uYou's own speed label shows it too.
        float savedRate = uYouSavedPlaybackRate;
        rate = savedRate;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gUYTSpeedApplying || gUYTSpeedButtonPressed) return;
            if (uYouSavedPlaybackRate != savedRate || uYouSavedPlaybackRate == 1.0f) return;
            [self setPlaybackRate:savedRate];
        });
    } else {
        UYTSavePlaybackRate(rate, NO);
    }
    %orig(rate);
    if (rate > 0.0f) UYTPostSpeedChanged(rate);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);

    if (!UYTIsMainVideoPlayer(self)) return;

    // Restore saved playback rate when player appears (on next runloop)
    float savedRate = [[NSUserDefaults standardUserDefaults] floatForKey:@"uYouSavedPlaybackRate"];
    if (savedRate > 0.0f && savedRate != 1.0f) {
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                if (UYTIsMainVideoPlayer(self)) {
                    [self setPlaybackRate:savedRate];
                }
            } @catch (NSException *e) {
                UYTPatchWarn(@"[uYouPatches] Failed to restore playback rate on appear: %@", e);
            }
        });
    }
}
%end
%end // gYouSpeedPlayerVC

// Hook the HAM Player to maintain rate (#681, #917)
%group gYouSpeedHAM
%hook HAMPlayerInternal
- (void)setRate:(float)rate {
    BOOL explicitChange = gUYTSpeedButtonPressed || gUYTSpeedApplying;
    if (!explicitChange && rate == 1.0f && uYouSavedPlaybackRate > 0.0f && uYouSavedPlaybackRate != 1.0f) {
        // Only block the reset if the player is actively playing (not pausing/resuming)
        float currentRate = UYTHAMPlayerInternalRate(self);
        if (currentRate > 0.0f && currentRate != 1.0f) {
            %orig(uYouSavedPlaybackRate);
            return;
        }
    }
    %orig(rate);
}
%end
%end // gYouSpeedHAM

// uYou's overlay speed buttons. One group per selector so a selector missing
// on some YouTube build only disables itself (a hook without %orig-able
// original would crash). A failed resolve falls back to uYou's own %orig.
%group gUYTButtonDecrease
%hook YTMainAppControlsOverlayView
- (void)didPressDecreasePlaybackRate {
    BOOL previous = gUYTSpeedButtonPressed;
    gUYTSpeedButtonPressed = YES;
    @try {
        if (!UYTHandleSpeedButton(self, -1)) %orig;
    } @finally {
        gUYTSpeedButtonPressed = previous;
    }
}
%end
%end // gUYTButtonDecrease

%group gUYTButtonReset
%hook YTMainAppControlsOverlayView
- (void)didPressResetPlaybackRate {
    BOOL previous = gUYTSpeedButtonPressed;
    gUYTSpeedButtonPressed = YES;
    @try {
        if (!UYTHandleSpeedButton(self, 0)) %orig;
    } @finally {
        gUYTSpeedButtonPressed = previous;
    }
}
%end
%end // gUYTButtonReset

%group gUYTButtonIncrease
%hook YTMainAppControlsOverlayView
- (void)didPressIncreasePlaybackRate {
    BOOL previous = gUYTSpeedButtonPressed;
    gUYTSpeedButtonPressed = YES;
    @try {
        if (!UYTHandleSpeedButton(self, 1)) %orig;
    } @finally {
        gUYTSpeedButtonPressed = previous;
    }
}
%end
%end // gUYTButtonIncrease

%group gUYTButtonUpdate
%hook YTMainAppControlsOverlayView
- (void)updatePlaybackRate {
    %orig;
    UYTUpdateResetSpeedButtonTitle(self, UYTCurrentActiveRate(self));
}
%end
%end // gUYTButtonUpdate

// Keeps the centre badge in sync with changes from the native speed sheet,
// YouSpeed or the buttons. Observer is target-action, removed in dealloc.
%group gUYTButtonLabelSync
%hook YTMainAppControlsOverlayView
- (void)didMoveToWindow {
    %orig;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self name:kUYTSpeedDidChangeNotification object:nil];
    if (self.window) {
        [center addObserver:self selector:@selector(uyt_speedDidChange:) name:kUYTSpeedDidChangeNotification object:nil];
        UYTUpdateResetSpeedButtonTitle(self, UYTCurrentActiveRate(self));
    }
}

%new
- (void)uyt_speedDidChange:(NSNotification *)notification {
    float rate = [notification.userInfo[@"rate"] floatValue];
    if (rate <= 0.0f) rate = UYTCurrentActiveRate(self);
    UYTUpdateResetSpeedButtonTitle(self, rate);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:kUYTSpeedDidChangeNotification object:nil];
    %orig;
}
%end
%end // gUYTButtonLabelSync

// Explicit user speed picks via native speed controls (#956): update the saved
// rate BEFORE %orig so HAMPlayerInternal -setRate: sees the new rate (including
// an explicit switch back to 1.0x Normal) and does not block it.
%group gVarispeedPersistence
%hook YTPlayerViewController
- (void)varispeedSwitchController:(id)controller didSelectRate:(float)rate {
    UYTSavePlaybackRate(rate, YES);
    BOOL previous = gUYTSpeedApplying;
    gUYTSpeedApplying = YES;
    @try {
        %orig;
    } @finally {
        gUYTSpeedApplying = previous;
    }
    UYTPostSpeedChanged(rate);
}
%end
%end // gVarispeedPersistence

%group gVarispeedOverlayPersistence
%hook YTPlayerOverlayManager
- (void)varispeedSwitchController:(id)controller didSelectRate:(float)rate {
    UYTSavePlaybackRate(rate, YES);
    BOOL previous = gUYTSpeedApplying;
    gUYTSpeedApplying = YES;
    @try {
        %orig;
    } @finally {
        gUYTSpeedApplying = previous;
    }
    UYTPostSpeedChanged(rate);
}
%end
%end // gVarispeedOverlayPersistence

%group gVarispeedOverlayModelPersistence
%hook YTPlayerOverlayManager
- (void)varispeedSwitchController:(id)controller didSelectRateModel:(id)model {
    float rate = UYTRateFromModel(model);
    // 0 from a model is invalid: never overwrite the saved rate with it.
    if (rate > 0.0f) UYTSavePlaybackRate(rate, YES);
    BOOL previous = gUYTSpeedApplying;
    if (rate > 0.0f) gUYTSpeedApplying = YES;
    @try {
        %orig;
    } @finally {
        gUYTSpeedApplying = previous;
    }
    UYTPostSpeedChanged(rate);
}
%end
%end // gVarispeedOverlayModelPersistence

%group gYouFullscreenFixes

// --- Fix Swipe-to-Exit Fullscreen When Related Videos Disabled (#57) ---
// Note: shouldShowAutonavEndscreen is already hooked in uYouPlus.xm (gSection5).
// Ensure the fullscreen engagement overlay doesn't block gestures
// when related videos are disabled
%hook YTFullscreenEngagementOverlayController
- (BOOL)isEnabled {
    // When noSuggestedVideo is enabled, completely disable the overlay
    // so it never appears and can't block swipe-to-dismiss
    if (UYTHideSuggestedVideoEnabled()) {
        return NO;
    }

    // Also check repeatVideo - existing behavior
    return IS_ENABLED(@"repeatVideo") ? NO : %orig;
}
%end

// Prevent the "More Videos" / "Related Videos" overlay from blocking
// user interaction when it has no content to show
%hook YTFullscreenEngagementOverlayView
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    // If noSuggestedVideo is enabled, pass touches through (don't consume them)
    if (UYTHideSuggestedVideoEnabled()) {
        [self.nextResponder touchesBegan:touches withEvent:event];
        return;
    }
    %orig;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (UYTHideSuggestedVideoEnabled()) {
        [self.nextResponder touchesMoved:touches withEvent:event];
        return;
    }
    %orig;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (UYTHideSuggestedVideoEnabled()) {
        [self.nextResponder touchesEnded:touches withEvent:event];
        return;
    }
    %orig;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (UYTHideSuggestedVideoEnabled()) {
        [self.nextResponder touchesCancelled:touches withEvent:event];
        return;
    }
    %orig;
}
%end

%end // gYouFullscreenFixes

// YouTube opens the related videos at the end of a video in fullscreen through
// these setters, which don't ask isEnabled above, so block them too (#1014).
%group gYouFullscreenEngagementSetters
%hook YTFullscreenEngagementOverlayController
- (void)setEnabled:(BOOL)enabled {
    %orig(UYTHideSuggestedVideoEnabled() ? NO : enabled);
}
- (void)setExpanded:(BOOL)expanded {
    %orig(UYTHideSuggestedVideoEnabled() ? NO : expanded);
}
- (void)setRelatedVideosVisible:(BOOL)visible {
    %orig(UYTHideSuggestedVideoEnabled() ? NO : visible);
}
%end
%end

// --- uYou "Reorder Tabs" integration ---------------------------------------
// Class is declared in uYouPlusThemes.h; category adds the init signature.
@interface settingsReorderTable (ReorderTabsIntegration)
- (instancetype)initWithTitle:(id)title items:(id)items defaultValues:(id)defaults key:(id)key header:(id)header footer:(id)footer;
@end

%group gReorderTabsIntegration
%hook settingsReorderTable
- (instancetype)initWithTitle:(id)title items:(id)items defaultValues:(id)defaults key:(id)key header:(id)header footer:(id)footer {
    if ([key isKindOfClass:[NSString class]] && [(NSString *)key isEqualToString:@"reorderedTabs"]) {
        @try {
            NSMutableArray *newItems = [items mutableCopy];
            NSMutableArray *newDefaults = [defaults mutableCopy];
            if (![newItems containsObject:@"Notifications"]) {
                [newItems addObject:@"Notifications"];
                [newDefaults addObject:@"FEnotifications_inbox"];
            }
            return %orig(title, newItems, newDefaults, key, header, footer);
        } @catch (NSException *e) {
            UYTPatchWarn(@"[uYouPatches] Reorder Tabs Notifications injection failed: %@", e);
        }
    }
    return %orig;
}
%end
%end

@interface YTFloatingPivotBarView : UIView
- (void)setRenderer:(id)renderer;
@end

// Private type for the item we inject. Keep uYou's historical 999 renderer
// alone so the legacy bar keeps whatever artwork uYou itself supplies.
static int const UYUPivotUYouIconType = 996;
static NSString * const UYUPivotUYouIdentifier = @"com.miro.uyou";
static NSString * const UYUPivotUYouLegacyIdentifier = @"uYou";
static NSString * const UYUPivotUYouTitle = @"uYou";

static id UYUPivotGet(id obj, NSString *name) {
    if (!obj || !name.length) return nil;
    SEL sel = NSSelectorFromString(name);
    if (![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static void UYUPivotSet(id obj, NSString *name, id value) {
    if (!obj || !name.length) return;
    SEL sel = NSSelectorFromString(name);
    if ([obj respondsToSelector:sel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(obj, sel, value);
        return;
    }
    NSString *key = name;
    if ([key hasPrefix:@"set"] && key.length > 4) {
        key = [key substringFromIndex:3];
        if ([key hasSuffix:@":"]) key = [key substringToIndex:key.length - 1];
        key = [[key substringToIndex:1].lowercaseString stringByAppendingString:[key substringFromIndex:1]];
    }
    @try {
        [obj setValue:value forKey:key];
    } @catch (NSException *exception) {}
}

static void UYUPivotSetInt(id obj, NSString *name, int value) {
    if (!obj || !name.length) return;
    SEL sel = NSSelectorFromString(name);
    if ([obj respondsToSelector:sel]) {
        ((void (*)(id, SEL, int))objc_msgSend)(obj, sel, value);
        return;
    }
    NSString *key = name;
    if ([key hasPrefix:@"set"] && key.length > 4) {
        key = [key substringFromIndex:3];
        if ([key hasSuffix:@":"]) key = [key substringToIndex:key.length - 1];
        key = [[key substringToIndex:1].lowercaseString stringByAppendingString:[key substringFromIndex:1]];
    }
    @try {
        [obj setValue:@(value) forKey:key];
    } @catch (NSException *exception) {}
}

static NSArray *UYUPivotItems(id renderer, NSString **setterName) {
    static NSArray *getters;
    static NSArray *setters;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        getters = @[@"itemsArray", @"items", @"pivotBarItemsArray", @"pivotBarItems"];
        setters = @[@"setItemsArray:", @"setItems:", @"setPivotBarItemsArray:", @"setPivotBarItems:"];
    });
    for (NSUInteger i = 0; i < getters.count; i++) {
        id value = UYUPivotGet(renderer, getters[i]);
        if ([value isKindOfClass:NSArray.class]) {
            if (setterName) *setterName = setters[i];
            return value;
        }
    }
    return nil;
}

static NSString *UYUPivotToken(id item, NSUInteger depth) {
    if (!item || depth > 3) return @"";

    for (NSString *key in @[@"pivotIdentifier", @"tabIdentifier", @"browseId"]) {
        id value = UYUPivotGet(item, key);
        if ([value isKindOfClass:NSString.class] && [value length]) {
            return ((NSString *)value).lowercaseString;
        }
    }

    for (NSString *key in @[@"pivotBarItemRenderer", @"pivotBarIconOnlyItemRenderer", @"renderer", @"item", @"supportedRenderer"]) {
        id nested = UYUPivotGet(item, key);
        if (nested && nested != item) {
            NSString *token = UYUPivotToken(nested, depth + 1);
            if (token.length) return token;
        }
    }

    id endpoint = UYUPivotGet(item, @"navigationEndpoint") ?: UYUPivotGet(item, @"navEndpoint") ?: UYUPivotGet(item, @"_navEndpoint");
    id browse = UYUPivotGet(endpoint, @"browseEndpoint") ?: endpoint;
    id browseId = UYUPivotGet(browse, @"browseId");
    if ([browseId isKindOfClass:NSString.class] && [browseId length]) {
        return ((NSString *)browseId).lowercaseString;
    }
    return @"";
}

static BOOL UYUUsesIconOnlyPivotItems(NSArray *items) {
    NSUInteger iconOnlyCount = 0;
    NSUInteger fullCount = 0;
    for (id item in items) {
        if (UYUPivotGet(item, @"pivotBarIconOnlyItemRenderer")) iconOnlyCount++;
        else if (UYUPivotGet(item, @"pivotBarItemRenderer")) fullCount++;
    }
    return iconOnlyCount > fullCount;
}

static BOOL UYUIsUYouIdentifier(NSString *identifier) {
    NSString *token = identifier.lowercaseString;
    if (!token.length) return NO;
    return [token isEqualToString:UYUPivotUYouIdentifier.lowercaseString]
        || [token isEqualToString:UYUPivotUYouLegacyIdentifier.lowercaseString];
}

static NSString *UYUPivotTokenKey(NSString *token) {
    NSString *value = token.lowercaseString;
    if (!value.length) return nil;
    if ([value containsString:@"com.miro.uyou"] || [value isEqualToString:@"uyou"]) return @"uyou";
    if ([value containsString:@"fenotifications_inbox"] || [value isEqualToString:@"notifications"]) return @"fenotifications_inbox";
    if ([value containsString:@"feshorts"] || [value isEqualToString:@"shorts"]) return @"feshorts";
    if ([value containsString:@"feuploads"] || [value isEqualToString:@"create"]) return @"feuploads";
    if ([value containsString:@"feexplore"] || [value isEqualToString:@"explore"]) return @"feexplore";
    if ([value containsString:@"fesubscriptions"] || [value isEqualToString:@"subscriptions"]) return @"fesubscriptions";
    if ([value containsString:@"feaccount"] || [value containsString:@"library"] || [value isEqualToString:@"you"]) return @"feaccount";
    if ([value containsString:@"fetrending"] || [value isEqualToString:@"trending"]) return @"fetrending";
    // uYou stores Home as FEwhat_to_watch. Missing this mapping made every
    // unlisted item (including Home) fall through to the end of the bar after
    // the Floaty Pivot Bar compatibility reorder.
    NSString *compact = [value stringByReplacingOccurrencesOfString:@"_" withString:@""];
    if ([value containsString:@"fewhat_to_watch"] || [compact containsString:@"fewhattowatch"] ||
        [value containsString:@"fetopmost"] || [value isEqualToString:@"home"]) {
        return @"fetopmost";
    }
    return nil;
}

static NSArray<NSString *> *UYUPivotReorderTokens(void) {
    NSArray *order = [[NSUserDefaults standardUserDefaults] arrayForKey:@"reorderedTabs"];
    if (!order.count) return @[];

    NSMutableArray<NSString *> *tokens = [NSMutableArray arrayWithCapacity:order.count];
    for (id value in order) {
        NSString *candidate = nil;
        if ([value isKindOfClass:NSString.class]) {
            candidate = value;
        } else if ([value isKindOfClass:NSDictionary.class]) {
            candidate = value[@"id"] ?: value[@"value"] ?: value[@"identifier"] ?: value[@"title"];
        }
        NSString *token = UYUPivotTokenKey(candidate);
        if (token) [tokens addObject:token];
    }
    return tokens.copy;
}

static NSDictionary<NSString *, NSString *> *UYUPivotHiddenTabKeys(void) {
    static NSDictionary *keys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = @{
            @"uyou": @"hideUYouTab",
            @"feshorts": @"hideShortsTab",
            @"feuploads": @"hideCreateTab",
            @"feexplore": @"hideExploreTab",
            @"fesubscriptions": @"hideSubscriptionsTab",
            @"feaccount": @"hideLibraryTab",
            @"fetrending": @"hideTrendingTab"
        };
    });
    return keys;
}

static BOOL UYUIsPivotTabHidden(NSString *token) {
    NSString *key = UYUPivotHiddenTabKeys()[token];
    if (!key) return NO;
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

static NSUInteger UYURemoveHiddenPivotTabs(NSMutableArray *items) {
    if (!items.count) return 0;
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
    [items enumerateObjectsUsingBlock:^(id item, NSUInteger idx, BOOL *stop) {
        NSString *token = UYUPivotTokenKey(UYUPivotToken(item, 0));
        if (token && UYUIsPivotTabHidden(token)) [indexes addIndex:idx];
    }];
    NSUInteger removed = indexes.count;
    if (removed) [items removeObjectsAtIndexes:indexes];
    return removed;
}

static NSArray *UYUPivotReorderedItems(NSArray *items) {
    NSArray<NSString *> *order = UYUPivotReorderTokens();
    if (!order.count) return items;

    NSMutableArray *result = [NSMutableArray arrayWithCapacity:items.count];
    NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
    for (NSString *token in order) {
        [items enumerateObjectsUsingBlock:^(id item, NSUInteger idx, BOOL *stop) {
            if ([used containsIndex:idx]) return;
            if (![UYUPivotTokenKey(UYUPivotToken(item, 0)) isEqualToString:token]) return;
            [result addObject:item];
            [used addIndex:idx];
            *stop = YES;
        }];
    }
    [items enumerateObjectsUsingBlock:^(id item, NSUInteger idx, BOOL *stop) {
        if (![used containsIndex:idx]) [result addObject:item];
    }];
    return result;
}

static id UYUMakeUYouBrowseCommand(void) {
    Class endpointClass = %c(YTIBrowseEndpoint);
    Class commandClass = %c(YTICommand);
    if (!endpointClass || !commandClass) return nil;

    id endpoint = [[endpointClass alloc] init];
    UYUPivotSet(endpoint, @"setBrowseId:", UYUPivotUYouIdentifier);
    id command = [[commandClass alloc] init];
    UYUPivotSet(command, @"setBrowseEndpoint:", endpoint);
    return command;
}

static BOOL UYUHasUYouPivotItem(NSArray *items) {
    for (id item in items) {
        if (UYUIsUYouIdentifier(UYUPivotToken(item, 0))) return YES;
    }
    return NO;
}

static BOOL UYUUYouTabHidden(void) {
    return UYUIsPivotTabHidden(@"uyou");
}

UIImage *UYUUYouGlyphIcon(CGSize size, UIColor *color, BOOL filled) {
    NSString *bundlePath = [[NSBundle mainBundle] pathForResource:@"uYouBundle" ofType:@"bundle"];
    if (!bundlePath.length) {
        for (NSString *candidate in @[@"/var/jb/Library/Application Support/uYouBundle.bundle",
                                      @"/Library/Application Support/uYouBundle.bundle"]) {
            if ([[NSFileManager defaultManager] fileExistsAtPath:candidate]) {
                bundlePath = candidate;
                break;
            }
        }
    }
    if (!bundlePath.length) return nil;

    NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
    // glyph = outlined uYou icon (unselected), glyph.filled = selected/filled variant
    // icon_clipped = solid blob fallback (used when neither glyph resource is available)
    NSString *resourceName = filled ? @"glyph.filled" : @"glyph";
    UIImage *icon = [UIImage imageWithContentsOfFile:[bundle pathForResource:resourceName ofType:@"png"]];
    if (!icon) {
        icon = [UIImage imageWithContentsOfFile:[bundle pathForResource:@"icon_clipped" ofType:@"png"]];
    }
    if (!icon) return nil;

    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    [icon drawInRect:CGRectMake(0, 0, size.width, size.height)];
    UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIImage *base = resized ?: icon;
    if (color) {
        if ([base respondsToSelector:@selector(imageWithTintColor:renderingMode:)]) {
            return [base imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
        return [%c(QTMIcon) tintImage:base color:color] ?: [base imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    return [base imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *UYUUYouPivotIcon(UIColor *color, BOOL isSelected) {
    return UYUUYouGlyphIcon(CGSizeMake(24, 24), color, isSelected);
}

static id UYUMakeUYouPivotItem(NSArray *items) {
    id supported = nil;

    if (UYUUsesIconOnlyPivotItems(items)) {
        id itemBar = [[%c(YTIPivotBarIconOnlyItemRenderer) alloc] init];
        UYUPivotSet(itemBar, @"setPivotIdentifier:", UYUPivotUYouIdentifier);
        id icon = [[%c(YTIIcon) alloc] init];
        UYUPivotSetInt(icon, @"setIconType:", UYUPivotUYouIconType);
        UYUPivotSet(itemBar, @"setIcon:", icon);
        supported = [[%c(YTIPivotBarSupportedRenderers) alloc] init];
        UYUPivotSet(supported, @"setPivotBarIconOnlyItemRenderer:", itemBar);
    }

    if (!supported) {
        Class rendererClass = %c(YTIPivotBarRenderer);
        SEL factory = @selector(pivotSupportedRenderersWithBrowseId:title:iconType:);
        if (rendererClass && [rendererClass respondsToSelector:factory]) {
            supported = ((id (*)(id, SEL, id, id, int))objc_msgSend)(
                rendererClass,
                factory,
                UYUPivotUYouIdentifier,
                UYUPivotUYouTitle,
                UYUPivotUYouIconType
            );
        }
    }

    if (!supported) {
        id itemBar = [[%c(YTIPivotBarItemRenderer) alloc] init];
        UYUPivotSet(itemBar, @"setPivotIdentifier:", UYUPivotUYouIdentifier);
        id icon = [[%c(YTIIcon) alloc] init];
        UYUPivotSetInt(icon, @"setIconType:", UYUPivotUYouIconType);
        UYUPivotSet(itemBar, @"setIcon:", icon);
        id command = UYUMakeUYouBrowseCommand();
        if (command) UYUPivotSet(itemBar, @"setNavigationEndpoint:", command);
        id formattedTitle = [%c(YTIFormattedString) formattedStringWithString:UYUPivotUYouTitle];
        UYUPivotSet(itemBar, @"setTitle:", formattedTitle);
        supported = [[%c(YTIPivotBarSupportedRenderers) alloc] init];
        UYUPivotSet(supported, @"setPivotBarItemRenderer:", itemBar);
    }

    id nested = UYUPivotGet(supported, @"pivotBarItemRenderer")
        ?: UYUPivotGet(supported, @"pivotBarIconOnlyItemRenderer");
    UYUPivotSet(nested, @"setPivotIdentifier:", UYUPivotUYouIdentifier);
    id icon = UYUPivotGet(nested, @"icon");
    if (!icon) {
        icon = [[%c(YTIIcon) alloc] init];
        UYUPivotSetInt(icon, @"setIconType:", UYUPivotUYouIconType);
        UYUPivotSet(nested, @"setIcon:", icon);
    }
    UYUPivotSetInt(icon, @"setIconType:", UYUPivotUYouIconType);

    if (nested && !UYUPivotGet(nested, @"navigationEndpoint") && !UYUPivotGet(nested, @"navEndpoint")) {
        id command = UYUMakeUYouBrowseCommand();
        if (command) UYUPivotSet(nested, @"setNavigationEndpoint:", command);
    }
    UYTDebugInfo(@"[uYouPatches] built uYou pivot item with browseId %@", UYUPivotUYouIdentifier);
    return supported;
}

static void UYUApplyUYouPivotItem(id bar, id renderer) {
    @try {
        NSString *setterName = nil;
        NSArray *items = UYUPivotItems(renderer, &setterName);
        if (!items) {
            UYTDebugInfo(@"[uYouPatches] no pivot item array on %@", NSStringFromClass([bar class]));
            return;
        }
        NSUInteger originalCount = items.count;

        NSMutableArray *working = [items mutableCopy];
        NSUInteger removed = UYURemoveHiddenPivotTabs(working);
        if (!UYUUYouTabHidden() && !UYUHasUYouPivotItem(working)) {
            id uYouItem = UYUMakeUYouPivotItem(working);
            if (uYouItem) [working addObject:uYouItem];
        }

        NSArray *finalItems = UYUPivotReorderedItems(working);
        BOOL changed = ![finalItems isEqualToArray:items];
        if (changed) {
            if ([items isKindOfClass:NSMutableArray.class]) {
                [(NSMutableArray *)items setArray:finalItems];
            } else if (setterName) {
                UYUPivotSet(renderer, setterName, finalItems);
            } else {
                UYTPatchWarn(@"[uYouPatches] could not persist pivot bar changes on %@",
                             NSStringFromClass([bar class]));
            }
        }

        UYTPatchInfo(@"[uYouPatches] %@: %lu -> %lu item(s), changed=%d, removed %lu hidden tab(s), uYou=%d",
                     NSStringFromClass([bar class]), (unsigned long)originalCount,
                     (unsigned long)finalItems.count, (int)changed, (unsigned long)removed,
                     (int)(UYUHasUYouPivotItem(finalItems) && !UYUUYouTabHidden()));
    } @catch (NSException *exception) {
        UYTPatchWarn(@"[uYouPatches] modern uYou tab injection failed on %@: %@",
                     NSStringFromClass([bar class]), exception.reason);
    }
}

%group gUYouPivotBarIcon
%hook YTAppPivotBarItemStyle
- (UIImage *)pivotBarItemIconImageWithIconType:(int)type color:(UIColor *)color useNewIcons:(BOOL)isNew selected:(BOOL)isSelected {
    if (type == UYUPivotUYouIconType) return UYUUYouPivotIcon(color, isSelected);
    return %orig;
}
- (UIImage *)pivotBarItemIconImageWithIconType:(int)type color:(UIColor *)color {
    if (type == UYUPivotUYouIconType) return UYUUYouPivotIcon(color, NO);
    return %orig;
}
%end
%end

// Only the Floaty Pivot Bar needs this compatibility pass. uYou itself already
// handles YTPivotBarView (tab injection, hide/reorder, and its own icon
// variants); hooking that class here replaced its behavior and broke Home
// placement on the legacy bar.
%group gUYouFloatingPivotBar
%hook YTFloatingPivotBarView
- (void)setRenderer:(id)renderer {
    UYUApplyUYouPivotItem(self, renderer);
    %orig(renderer);
}
%end
%end

%ctor {
    // Load saved playback rate
    float savedRate = [[NSUserDefaults standardUserDefaults] floatForKey:@"uYouSavedPlaybackRate"];
    if (savedRate > 0.0f) {
        uYouSavedPlaybackRate = savedRate;
    }

    // Always initialize core uYou fixes
    %init(gYouFixes);

    // Notifications row in uYou's Reorder Tabs table
    if (%c(settingsReorderTable)) {
        %init(gReorderTabsIntegration);
    }

    // Inject uYou's own tab into the Floaty Pivot Bar. The legacy bar is left
    // entirely to uYou's own implementation.
    Class pivotStyleClass = %c(YTAppPivotBarItemStyle);
    if (pivotStyleClass && [pivotStyleClass instancesRespondToSelector:
        @selector(pivotBarItemIconImageWithIconType:color:useNewIcons:selected:)]) {
        %init(gUYouPivotBarIcon);
    }
    if (%c(YTFloatingPivotBarView) != Nil) {
        %init(gUYouFloatingPivotBar);
    }

    // Varispeed fallback: only when YTPlayerViewController really implements
    // varispeedController (otherwise %orig would be NULL -> null-IMP crash).
    Class playerVCClass = %c(YTPlayerViewController);
    if (playerVCClass && [playerVCClass instancesRespondToSelector:@selector(varispeedController)]) {
        %init(gVarispeedFallbackFix);
    }
    if (playerVCClass && [playerVCClass instancesRespondToSelector:
        @selector(varispeedSwitchController:didSelectRate:)]) {
        %init(gVarispeedPersistence);
    }
    Class overlayManagerClass = objc_getClass("YTPlayerOverlayManager");
    if (overlayManagerClass && [overlayManagerClass instancesRespondToSelector:
        @selector(varispeedSwitchController:didSelectRate:)]) {
        %init(gVarispeedOverlayPersistence);
    }

    // Always on: downloads flow through these hooks regardless of the
    // kReplaceYTDownloadWithuYou toggle (that toggle only reroutes the button).
    UYTPatchInfo(@"[uYouPatches] arming gYouDownloadFixes (toggle=%d)", (int)IS_ENABLED(kReplaceYTDownloadWithuYou));
    %init(gYouDownloadFixes);

    // Speed fixes: every group is armed on its own class/selector checks, so a
    // missing selector on one YouTube build never disables the others.
    // Note: HAMPlayerInternal exposes _rate as an ivar (no -rate getter on
    // modern YouTube), so UYTHAMPlayerInternalRate reads it safely.
    Class overlayVCClass = %c(YTMainAppVideoPlayerOverlayViewController);
    Class hamPlayerClass = %c(HAMPlayerInternal);
    if (overlayVCClass && [overlayVCClass instancesRespondToSelector:@selector(setPlaybackRate:)]) {
        %init(gYouSpeedOverlayVC);
    }
    if (playerVCClass && [playerVCClass instancesRespondToSelector:@selector(setPlaybackRate:)]) {
        %init(gYouSpeedPlayerVC);
    }
    if (hamPlayerClass && [hamPlayerClass instancesRespondToSelector:@selector(setRate:)]) {
        %init(gYouSpeedHAM);
    }

    // Multi-speed 0.25x-5.0x: on by default (only explicit YSMS=NO disables it).
    // The outermost MLHAMQueuePlayer -setRate: is installed later, from the
    // main queue, so it sits above YouSpeed's hook.
    if (UYTMultiSpeedEnabled()) {
        Class varispeedClass = objc_getClass("YTVarispeedSwitchController");
        if (varispeedClass && [varispeedClass instancesRespondToSelector:@selector(init)]) {
            %init(gUYTVarispeedOptions);
        }
        Class varispeedImplClass = objc_getClass("YTVarispeedSwitchControllerImpl");
        if (varispeedImplClass && [varispeedImplClass instancesRespondToSelector:@selector(init)]) {
            %init(gUYTVarispeedOptionsImpl);
        }
        UYTInstallMaxRateOverrides();
    }

    // uYou adds its speed buttons when it starts, which is after this.
    dispatch_async(dispatch_get_main_queue(), ^{
        static BOOL queueRateInstalled = NO;
        if (!queueRateInstalled && UYTMultiSpeedEnabled()) {
            Class queuePlayerClass = objc_getClass("MLHAMQueuePlayer");
            if (queuePlayerClass && [queuePlayerClass instancesRespondToSelector:@selector(setRate:)]) {
                queueRateInstalled = YES;
                %init(gUYTQueuePlayerRate);
            }
        }
        Class overlayClass = %c(YTMainAppControlsOverlayView);
        if (!overlayClass) return;
        if ([overlayClass instancesRespondToSelector:@selector(didPressDecreasePlaybackRate)]) {
            %init(gUYTButtonDecrease);
        }
        if ([overlayClass instancesRespondToSelector:@selector(didPressResetPlaybackRate)]) {
            %init(gUYTButtonReset);
        }
        if ([overlayClass instancesRespondToSelector:@selector(didPressIncreasePlaybackRate)]) {
            %init(gUYTButtonIncrease);
        }
        if ([overlayClass instancesRespondToSelector:@selector(updatePlaybackRate)]) {
            %init(gUYTButtonUpdate);
        }
        if ([overlayClass instancesRespondToSelector:@selector(resetPlaybackRateButtonView)] &&
            [overlayClass instancesRespondToSelector:@selector(didMoveToWindow)] &&
            [overlayClass instancesRespondToSelector:@selector(dealloc)]) {
            %init(gUYTButtonLabelSync);
        }
    });

    if (overlayManagerClass && [overlayManagerClass instancesRespondToSelector:@selector(varispeedSwitchController:didSelectRateModel:)]) {
        %init(gVarispeedOverlayModelPersistence);
    }

    // Initialize fullscreen fixes (always active when noSuggestedVideo is used)
    %init(gYouFullscreenFixes);
    Class engagementClass = %c(YTFullscreenEngagementOverlayController);
    if ([engagementClass instancesRespondToSelector:@selector(setEnabled:)] &&
        [engagementClass instancesRespondToSelector:@selector(setExpanded:)] &&
        [engagementClass instancesRespondToSelector:@selector(setRelatedVideosVisible:)]) {
        %init(gYouFullscreenEngagementSetters);
    }

    // Initialize thumbnail camera roll fix (Issue #87)
    if (%c(DownloadsManager)) {
        %init(gYouThumbnailFixes);
    }
}
