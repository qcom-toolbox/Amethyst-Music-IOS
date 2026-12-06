#import "AMSheets.h"
#import "AMMainTabController.h"
#import "AMClient.h"
#import <MediaPlayer/MediaPlayer.h>
#import <MobileCoreServices/MobileCoreServices.h>

void AMPresentSheet(UIViewController *root) {
    AMNavigationController *nav = [[AMNavigationController alloc] initWithRootViewController:root];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    AMApplyBarTheme(nav.navigationBar, [AMAppModel shared].theme);
    [AMTopViewController() presentViewController:nav animated:YES completion:nil];
}

static void AMAddCloseButton(UIViewController *vc) {
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"close") style:UIBarButtonItemStylePlain
                                                                          target:vc action:@selector(close)];
}

/// A text field row whose value lives in the controller (typing never rebuilds the table).
static AMRow *AMFieldRow(AMListViewController *vc, NSString *placeholder, NSString *(^get)(void), void (^set)(NSString *)) {
    return [AMRow reuse:@"AMTextFieldCell" height:44 configure:^(AMTextFieldCell *c) {
        AMTheme *t = [vc currentTheme];
        UITextField *f = c.field;
        [f removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        f.text = get();
        f.textColor = t.text;
        if (AMSystemVersion() >= 6) {
            f.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:@{NSForegroundColorAttributeName: t.textMuted}];
        } else {
            f.placeholder = placeholder;
        }
        f.keyboardAppearance = t.isLight ? UIKeyboardAppearanceLight : UIKeyboardAppearanceDark;
        f.autocapitalizationType = UITextAutocapitalizationTypeSentences;
        f.secureTextEntry = NO;
        f.accessibilityLabel = placeholder;
        objc_setAssociatedObject(f, "am_set", set, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [f addTarget:vc action:@selector(amFieldChanged:) forControlEvents:UIControlEventEditingChanged];
    } select:nil];
}

/// "Label …… value" row with a disclosure indicator.
static AMRow *AMValueRow(AMListViewController *vc, NSString *title, NSString *(^value)(void), void (^select)(void)) {
    return [AMRow reuse:@"Value1" height:44 configure:^(UITableViewCell *c) {
        c.textLabel.text = title;
        c.detailTextLabel.text = value();
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } select:select];
}

@interface AMListViewController (AMSheetFields)
- (void)amFieldChanged:(UITextField *)field;
- (void)close;
- (void)fieldsChanged;
@end

@implementation AMListViewController (AMSheetFields)
- (void)amFieldChanged:(UITextField *)field {
    void (^set)(NSString *) = objc_getAssociatedObject(field, "am_set");
    if (set) set(field.text ?: @"");
    [self fieldsChanged];
}
- (void)close { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }
- (void)fieldsChanged {}
@end

#pragma mark - Genre picker

@interface AMGenrePickerViewController : AMListViewController
- (instancetype)initWithGenre:(NSString *)genre done:(void (^)(NSString *genre))done;
@end

@implementation AMGenrePickerViewController {
    NSString *_genre;
    void (^_done)(NSString *);
}
- (instancetype)initWithGenre:(NSString *)genre done:(void (^)(NSString *))done {
    if ((self = [super initGrouped:YES])) {
        _genre = genre ?: AMUntaggedGenre;
        _done = [done copy];
        self.title = AMTr(@"label_genre");
    }
    return self;
}
- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    NSArray *options = m.allGenres.count ? m.allGenres : [AMClient defaultGenres];
    NSMutableSet *set = [NSMutableSet setWithArray:options];
    [set addObject:_genre];
    NSArray *sorted = [set.allObjects sortedArrayUsingSelector:@selector(compare:)];
    AMSection *s = [AMSection title:nil];
    __weak AMGenrePickerViewController *weakSelf = self;
    NSString *current = _genre;
    for (NSString *g in sorted) {
        [s.rows addObject:[AMRow reuse:@"Default" height:44 configure:^(UITableViewCell *c) {
            c.textLabel.text = [g isEqualToString:AMUntaggedGenre] ? AMTr(@"genre_other") : g;
            c.accessoryType = [g isEqualToString:current] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        } select:^{
            AMGenrePickerViewController *s2 = weakSelf;
            if (!s2) return;
            if (s2->_done) s2->_done(g);
            [s2.navigationController popViewControllerAnimated:YES];
        }]];
    }
    return @[s];
}
@end

static NSString *AMGenreLabel(NSString *g) { return [g isEqualToString:AMUntaggedGenre] ? AMTr(@"genre_other") : g; }

#pragma mark - Cover picker (UIImagePickerController works on every version)

@interface AMCoverPicker : NSObject <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
+ (void)pickFrom:(UIViewController *)vc done:(void (^)(NSData *jpeg))done;
@end

@implementation AMCoverPicker {
    void (^_done)(NSData *);
    AMCoverPicker *_retainSelf;
}
+ (void)pickFrom:(UIViewController *)vc done:(void (^)(NSData *))done {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
    AMCoverPicker *p = [AMCoverPicker new];
    p->_done = [done copy];
    p->_retainSelf = p;
    UIImagePickerController *picker = [UIImagePickerController new];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.mediaTypes = @[(NSString *)kUTTypeImage];
    picker.delegate = p;
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    [vc presentViewController:picker animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    NSData *jpeg = img ? UIImageJPEGRepresentation(img, 0.9) : nil;
    void (^done)(NSData *) = _done;
    [picker dismissViewControllerAnimated:YES completion:^{ if (jpeg && done) done(jpeg); }];
    _retainSelf = nil;
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
    _retainSelf = nil;
}
@end

#pragma mark - Create playlist

@implementation AMCreatePlaylistViewController {
    NSString *_name;
    BOOL _public;
    UIBarButtonItem *_create;
}

- (instancetype)init {
    if ((self = [super initGrouped:YES])) {
        _name = @"";
        _public = YES;
        self.title = AMTr(@"create_playlist");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
    _create = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"create") style:UIBarButtonItemStyleDone target:self action:@selector(create)];
    self.navigationItem.rightBarButtonItem = _create;
    [self fieldsChanged];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    AMTextFieldCell *c = (AMTextFieldCell *)[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    if ([c isKindOfClass:[AMTextFieldCell class]]) [c.field becomeFirstResponder];
}

- (void)fieldsChanged { _create.enabled = AMTrim(_name).length > 0; }

- (void)create {
    if (!AMTrim(_name).length) return;
    [[AMAppModel shared] createPlaylist:AMTrim(_name) isPublic:_public];
    [self close];
}

- (NSArray<AMSection *> *)buildSections {
    __weak AMCreatePlaylistViewController *weakSelf = self;
    AMSection *s = [AMSection title:nil];
    [s.rows addObject:AMFieldRow(self, AMTr(@"playlist_name"), ^NSString *{
        AMCreatePlaylistViewController *x = weakSelf; return x ? x->_name : @"";
    }, ^(NSString *v) { AMCreatePlaylistViewController *x = weakSelf; if (x) x->_name = v; })];
    NSString *title = AMTr(@"public_playlist");
    BOOL on = _public;
    [s.rows addObject:[AMRow reuse:@"AMSwitchCell" height:[AMSwitchCell heightForTitle:title hint:nil width:self.view.bounds.size.width]
                         configure:^(AMSwitchCell *c) {
        AMTheme *t = [weakSelf currentTheme];
        c.titleLabel.text = title;
        c.titleLabel.textColor = t.text;
        c.hintLabel.text = nil;
        c.toggle.on = on;
        c.toggle.onTintColor = t.accent;
        c.onChange = ^(BOOL v) { AMCreatePlaylistViewController *x = weakSelf; if (x) x->_public = v; };
    } select:nil]];
    return @[s];
}

@end

#pragma mark - Add to playlist

@implementation AMAddToPlaylistViewController {
    AMTrack *_track;
}

- (instancetype)initWithTrack:(AMTrack *)track {
    if ((self = [super initGrouped:YES])) {
        _track = track;
        self.title = AMTr(@"add_to_playlist");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    AMSection *s = [AMSection title:nil];
    if (!m.playlists.count) [s.rows addObject:[self messageRow:AMTr(@"no_playlists_available")]];
    __weak AMAddToPlaylistViewController *weakSelf = self;
    AMTrack *track = _track;
    for (AMPlaylist *p in m.playlists) {
        [s.rows addObject:[AMRow reuse:@"AMResultCell" height:60 configure:^(AMResultCell *c) {
            AMTheme *t = [weakSelf currentTheme];
            c.coverSize = 44;
            c.roundCover = NO;
            c.cover.placeholderIcon = @"playlist_big";
            c.cover.url = [m playlistCovers:p limit:1].firstObject;
            c.titleLabel.text = p.name;
            c.subtitleLabel.text = AMTracksCount(p.songIds.count);
            if ([p containsTrackId:track.trackId]) {
                UIImageView *check = [[UIImageView alloc] initWithImage:AMIcon(@"check")];
                check.tintColor = t.accent;
                c.trailingIcon = check;
            } else c.trailingIcon = nil;
        } select:^{
            [m addToPlaylist:p track:track];
            [weakSelf close];
        }]];
    }
    return @[s];
}

@end

#pragma mark - Add songs

@interface AMAddSongsViewController () <UISearchBarDelegate>
@end

@implementation AMAddSongsViewController {
    AMPlaylist *_playlist;
    NSSet *_existing;
    NSMutableSet *_selected;
    NSString *_query;
    UISearchBar *_search;
    UIBarButtonItem *_add;
}

- (instancetype)initWithPlaylist:(AMPlaylist *)playlist existing:(NSSet<NSNumber *> *)existing {
    if ((self = [super initGrouped:NO])) {
        _playlist = playlist;
        _existing = [existing copy];
        _selected = [NSMutableSet set];
        _query = @"";
        self.title = AMTr(@"add_songs");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
    _add = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"add_song") style:UIBarButtonItemStyleDone target:self action:@selector(addSelected)];
    _add.enabled = NO;
    self.navigationItem.rightBarButtonItem = _add;
    _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    _search.searchBarStyle = UISearchBarStyleMinimal;
    _search.placeholder = AMTr(@"search_placeholder");
    _search.delegate = self;
    _search.autocorrectionType = UITextAutocorrectionTypeNo;
    _search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    AMTheme *t = [self currentTheme];
    _search.tintColor = t.accent;
    _search.keyboardAppearance = t.isLight ? UIKeyboardAppearanceLight : UIKeyboardAppearanceDark;
    self.tableView.tableHeaderView = _search;
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText { _query = searchText ?: @""; [self reload]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }

- (NSArray<AMTrack *> *)available {
    NSMutableArray *a = [NSMutableArray array];
    for (AMTrack *t in [AMAppModel shared].tracks) if (![_existing containsObject:@(t.trackId)]) [a addObject:t];
    return a;
}

- (void)addSelected {
    NSMutableArray *chosen = [NSMutableArray array];
    for (AMTrack *t in [self available]) if ([_selected containsObject:@(t.trackId)]) [chosen addObject:t];
    if (!chosen.count) return;
    [[AMAppModel shared] addTracks:chosen toPlaylist:_playlist];
    [self close];
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    NSArray *available = [self available];
    NSString *q = AMSearchPrepare(_query);
    AMSection *s = [AMSection title:nil];
    if (!available.count) [s.rows addObject:[self messageRow:AMTr(@"no_songs_available_to_add")]];
    __weak AMAddSongsViewController *weakSelf = self;
    for (AMTrack *t in available) {
        if (q.length && !(AMSearchMatches(t.title, q) || AMSearchMatches(t.artist, q) || AMSearchMatches(t.genre, q))) continue;
        NSNumber *tid = @(t.trackId);
        [s.rows addObject:[AMRow reuse:@"AMResultCell" height:60 configure:^(AMResultCell *c) {
            AMAddSongsViewController *x = weakSelf;
            AMTheme *th = [x currentTheme];
            BOOL on = [x->_selected containsObject:tid];
            c.coverSize = 44;
            c.roundCover = NO;
            c.cover.placeholderIcon = @"note_big";
            c.cover.url = [m coverURL:t];
            c.titleLabel.text = t.title;
            c.subtitleLabel.text = t.artist;
            UIImageView *mark = [[UIImageView alloc] initWithImage:AMIcon(on ? @"check_circle" : @"circle")];
            mark.tintColor = on ? th.accent : th.textMuted;
            c.trailingIcon = mark;
            c.accessibilityTraits = on ? UIAccessibilityTraitSelected : UIAccessibilityTraitNone;
        } select:^{
            AMAddSongsViewController *x = weakSelf;
            if (!x) return;
            if ([x->_selected containsObject:tid]) [x->_selected removeObject:tid]; else [x->_selected addObject:tid];
            x->_add.enabled = x->_selected.count > 0;
            [x reload];
        }]];
    }
    return @[s];
}

@end

#pragma mark - Upload

@interface AMUploadViewController () <UIDocumentPickerDelegate, MPMediaPickerControllerDelegate>
@end

@implementation AMUploadViewController {
    NSString *_title, *_artist, *_album, *_genre;
    NSData *_music, *_cover;
    NSString *_musicName, *_coverName;
    BOOL _exporting;
    UIBarButtonItem *_upload;
}

- (instancetype)init {
    if ((self = [super initGrouped:YES])) {
        _title = @""; _artist = @""; _album = @"";
        _genre = AMUntaggedGenre;
        self.title = AMTr(@"upload");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
    _upload = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"upload") style:UIBarButtonItemStyleDone target:self action:@selector(upload)];
    self.navigationItem.rightBarButtonItem = _upload;
    [self fieldsChanged];
}

- (void)fieldsChanged { _upload.enabled = _music && _title.length && _artist.length; }

- (void)upload {
    if (!_music) return;
    [[AMAppModel shared] uploadTitle:_title artist:_artist genre:_genre album:_album music:_music musicName:_musicName
                               cover:_cover coverName:_coverName];
    [self close];
}

- (void)pickMusic {
    [self.view endEditing:YES];
    Class picker = NSClassFromString(@"UIDocumentPickerViewController");
    if (picker) { // iOS 8+: the Files / iCloud Drive picker
        id vc = [[picker alloc] initWithDocumentTypes:@[(NSString *)kUTTypeAudio] inMode:UIDocumentPickerModeImport];
        [vc setDelegate:self];
        [self presentViewController:vc animated:YES completion:nil];
        return;
    }
    // iOS 7: songs from the music library.
    MPMediaPickerController *mp = [[MPMediaPickerController alloc] initWithMediaTypes:MPMediaTypeMusic];
    mp.allowsPickingMultipleItems = NO;
    mp.delegate = self;
    [self presentViewController:mp animated:YES completion:nil];
}

- (void)gotMusic:(NSData *)data name:(NSString *)name {
    _music = data;
    _musicName = name;
    if (!_title.length) _title = name.stringByDeletingPathExtension;
    [self fieldsChanged];
    [self reload];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (data) [self gotMusic:data name:url.lastPathComponent];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.firstObject) [self documentPicker:controller didPickDocumentAtURL:urls.firstObject];
}

- (void)mediaPickerDidCancel:(MPMediaPickerController *)mediaPicker { [mediaPicker dismissViewControllerAnimated:YES completion:nil]; }

- (void)mediaPicker:(MPMediaPickerController *)mediaPicker didPickMediaItems:(MPMediaItemCollection *)collection {
    [mediaPicker dismissViewControllerAnimated:YES completion:nil];
    MPMediaItem *item = collection.items.firstObject;
    NSURL *assetURL = [item valueForProperty:MPMediaItemPropertyAssetURL];
    if (!assetURL) { [[AMAppModel shared] showError:AMTr(@"no_file_selected")]; return; } // DRM-protected or cloud-only
    NSString *songTitle = [item valueForProperty:MPMediaItemPropertyTitle] ?: @"song";
    NSString *songArtist = [item valueForProperty:MPMediaItemPropertyArtist];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:assetURL options:nil];
    AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetAppleM4A];
    NSURL *out = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"upload.m4a"]];
    [[NSFileManager defaultManager] removeItemAtURL:out error:NULL];
    export.outputURL = out;
    export.outputFileType = AVFileTypeAppleM4A;
    _exporting = YES;
    [self reload];
    __weak AMUploadViewController *weakSelf = self;
    [export exportAsynchronouslyWithCompletionHandler:^{
        NSData *data = export.status == AVAssetExportSessionStatusCompleted ? [NSData dataWithContentsOfURL:out] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            AMUploadViewController *s = weakSelf;
            if (!s) return;
            s->_exporting = NO;
            if (data) {
                if (!s->_artist.length && songArtist.length) s->_artist = songArtist;
                [s gotMusic:data name:[songTitle stringByAppendingPathExtension:@"m4a"]];
            } else [s reload];
        });
    }];
}

- (NSArray<AMSection *> *)buildSections {
    __weak AMUploadViewController *weakSelf = self;
    AMSection *fields = [AMSection title:nil];
    [fields.rows addObject:AMFieldRow(self, AMTr(@"label_title"), ^NSString *{ return weakSelf ? ((__typeof__(self))weakSelf)->_title : @""; },
                                      ^(NSString *v) { if (weakSelf) ((__typeof__(self))weakSelf)->_title = v; })];
    [fields.rows addObject:AMFieldRow(self, AMTr(@"label_artist"), ^NSString *{ return weakSelf ? ((__typeof__(self))weakSelf)->_artist : @""; },
                                      ^(NSString *v) { if (weakSelf) ((__typeof__(self))weakSelf)->_artist = v; })];
    [fields.rows addObject:AMFieldRow(self, [NSString stringWithFormat:@"%@ (%@)", AMTr(@"label_album"), AMTr(@"optional")],
                                      ^NSString *{ return weakSelf ? ((__typeof__(self))weakSelf)->_album : @""; },
                                      ^(NSString *v) { if (weakSelf) ((__typeof__(self))weakSelf)->_album = v; })];
    [fields.rows addObject:AMValueRow(self, AMTr(@"label_genre"), ^NSString *{ return AMGenreLabel(weakSelf ? ((__typeof__(self))weakSelf)->_genre : AMUntaggedGenre); }, ^{
        AMUploadViewController *s = weakSelf;
        AMGenrePickerViewController *g = [[AMGenrePickerViewController alloc] initWithGenre:s->_genre done:^(NSString *genre) {
            AMUploadViewController *x = weakSelf;
            if (x) { x->_genre = genre; [x reload]; }
        }];
        [s.navigationController pushViewController:g animated:YES];
    })];
    AMSection *files = [AMSection title:nil];
    [files.rows addObject:AMValueRow(self, AMTr(@"label_music"), ^NSString *{
        AMUploadViewController *s = weakSelf;
        if (s->_exporting) return @"…";
        return s->_musicName ?: AMTr(@"no_file_selected");
    }, ^{ [weakSelf pickMusic]; })];
    [files.rows addObject:AMValueRow(self, AMTr(@"label_cover_art"), ^NSString *{
        return ((__typeof__(self))weakSelf)->_coverName ?: AMTr(@"optional");
    }, ^{
        [AMCoverPicker pickFrom:weakSelf done:^(NSData *jpeg) {
            AMUploadViewController *x = weakSelf;
            if (!x) return;
            x->_cover = jpeg;
            x->_coverName = @"cover.jpg";
            [x reload];
        }];
    })];
    return @[fields, files];
}

@end

#pragma mark - Edit track

@implementation AMEditTrackViewController {
    AMTrack *_track;
    NSString *_title, *_artist, *_album, *_genre;
    NSData *_cover;
    NSString *_coverName;
}

static const NSInteger kDeleteSteps = 5;

- (instancetype)initWithTrack:(AMTrack *)track {
    if ((self = [super initGrouped:YES])) {
        _track = track;
        _title = track.title ?: @"";
        _artist = track.artist ?: @"";
        _album = track.album ?: @"";
        _genre = track.genre.length ? track.genre : AMUntaggedGenre;
        self.title = AMTr(@"edit_metadata");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"save_changes") style:UIBarButtonItemStyleDone
                                                                              target:self action:@selector(save)];
}

- (void)save {
    [[AMAppModel shared] editTrack:_track.trackId title:_title artist:_artist genre:_genre album:_album cover:_cover coverName:_coverName];
    [self close];
}

- (void)confirmDelete:(NSInteger)step {
    __weak AMEditTrackViewController *weakSelf = self;
    NSString *message = AMTr([NSString stringWithFormat:@"delete_confirm_%ld", (long)MIN(MAX(step, 1), kDeleteSteps)]);
    [AMAlert showAlertFrom:self title:AMTr(@"delete_track") message:message buttons:@[
        [AMAlertButton cancel:AMTr(@"close") handler:nil],
        [AMAlertButton destructive:AMTr(@"delete_track") handler:^{
            AMEditTrackViewController *s = weakSelf;
            if (!s) return;
            if (step < kDeleteSteps) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf confirmDelete:step + 1];
                });
            } else {
                [[AMAppModel shared] deleteTrack:s->_track.trackId];
                [s close];
            }
        }]]];
}

- (NSArray<AMSection *> *)buildSections {
    __weak AMEditTrackViewController *weakSelf = self;
    AMAppModel *m = [AMAppModel shared];
    AMSection *cover = [AMSection title:nil];
    NSURL *coverURL = [m coverURL:_track];
    NSData *picked = _cover;
    [cover.rows addObject:[AMRow reuse:@"AMEditCoverCell" height:136 configure:^(UITableViewCell *c) {
        c.backgroundColor = [UIColor clearColor];
        AMCoverView *v = (AMCoverView *)[c.contentView viewWithTag:42];
        if (!v) {
            v = [[AMCoverView alloc] initWithFrame:CGRectMake(0, 8, 120, 120)];
            v.tag = 42;
            v.layer.cornerRadius = 12;
            v.clipsToBounds = YES;
            v.placeholderIcon = @"note_big";
            v.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
            [c.contentView addSubview:v];
        }
        v.center = CGPointMake(c.contentView.bounds.size.width / 2, 68);
        [v applyTheme];
        if (picked) { v.url = nil; v.imageView.image = [UIImage imageWithData:picked]; }
        else v.url = coverURL;
    } select:nil]];

    AMSection *fields = [AMSection title:nil];
    [fields.rows addObject:AMFieldRow(self, AMTr(@"label_title"), ^NSString *{ return weakSelf ? ((__typeof__(self))weakSelf)->_title : @""; },
                                      ^(NSString *v) { if (weakSelf) ((__typeof__(self))weakSelf)->_title = v; })];
    [fields.rows addObject:AMFieldRow(self, AMTr(@"label_artist"), ^NSString *{ return weakSelf ? ((__typeof__(self))weakSelf)->_artist : @""; },
                                      ^(NSString *v) { if (weakSelf) ((__typeof__(self))weakSelf)->_artist = v; })];
    [fields.rows addObject:AMFieldRow(self, [NSString stringWithFormat:@"%@ (%@)", AMTr(@"label_album"), AMTr(@"optional")],
                                      ^NSString *{ return weakSelf ? ((__typeof__(self))weakSelf)->_album : @""; },
                                      ^(NSString *v) { if (weakSelf) ((__typeof__(self))weakSelf)->_album = v; })];
    [fields.rows addObject:AMValueRow(self, AMTr(@"label_genre"), ^NSString *{ return AMGenreLabel(weakSelf ? ((__typeof__(self))weakSelf)->_genre : AMUntaggedGenre); }, ^{
        AMEditTrackViewController *s = weakSelf;
        AMGenrePickerViewController *g = [[AMGenrePickerViewController alloc] initWithGenre:s->_genre done:^(NSString *genre) {
            AMEditTrackViewController *x = weakSelf;
            if (x) { x->_genre = genre; [x reload]; }
        }];
        [s.navigationController pushViewController:g animated:YES];
    })];
    [fields.rows addObject:AMValueRow(self, AMTr(@"label_cover_art"), ^NSString *{
        return ((__typeof__(self))weakSelf)->_coverName ?: AMTr(@"keep_current");
    }, ^{
        [AMCoverPicker pickFrom:weakSelf done:^(NSData *jpeg) {
            AMEditTrackViewController *x = weakSelf;
            if (!x) return;
            x->_cover = jpeg;
            x->_coverName = @"cover.jpg";
            [x reload];
        }];
    })];

    AMSection *danger = [AMSection title:nil];
    [danger.rows addObject:[AMRow reuse:@"Default" height:44 configure:^(UITableViewCell *c) {
        c.textLabel.text = AMTr(@"delete_track");
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.textColor = [UIColor colorWithRed:1 green:0.28 blue:0.34 alpha:1];
    } select:^{ [weakSelf confirmDelete:1]; }]];
    return @[cover, fields, danger];
}

@end
