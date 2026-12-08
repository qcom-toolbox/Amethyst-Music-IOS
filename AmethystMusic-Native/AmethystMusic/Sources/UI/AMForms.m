#import "AMForms.h"
#import <objc/message.h>
#import "AMClient.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <MobileCoreServices/MobileCoreServices.h>

#pragma mark - Fields

UITextField *AMMakeFormField(NSString *placeholder) {
    UITextField *f = [UITextField new];
    f.placeholder = placeholder;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.font = [UIFont systemFontOfSize:17];
    f.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    return f;
}

UITableViewCell *AMFormFieldCell(UITableView *tableView, NSString *label, UITextField *field) {
    // One cell per field (they're few), so the field keeps its text and focus across reloads.
    static char kCellKey;
    UITableViewCell *c = objc_getAssociatedObject(field, &kCellKey);
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        field.frame = CGRectInset(c.contentView.bounds, 15, 0);
        field.accessibilityLabel = label;
        [c.contentView addSubview:field];
        objc_setAssociatedObject(field, &kCellKey, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return c;
}

void AMSetContentType(UITextField *field, NSString *type) {
    SEL sel = NSSelectorFromString(@"setTextContentType:");
    // A direct send: UITextField answers setTextContentType: (iOS 10+) but is not KVC-compliant for
    // "textContentType", so setValue:forKey: throws.
    if ([field respondsToSelector:sel]) ((void (*)(id, SEL, id))objc_msgSend)(field, sel, type);
}

static void AMAddCloseButton(UIViewController *vc) {
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                        target:vc action:@selector(amClose)];
}

@interface UIViewController (AMFormClose)
- (void)amClose;
@end
@implementation UIViewController (AMFormClose)
- (void)amClose { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }
@end

#pragma mark - Playlists

void AMPromptCreatePlaylist(UIViewController *vc) {
    [AMAlert promptFrom:vc title:AMTr(@"create_playlist") text:nil placeholder:AMTr(@"playlist_name")
                okTitle:AMTr(@"create") cancelTitle:AMTr(@"close") done:^(NSString *text) {
        NSString *name = AMTrim(text);
        if (name.length) [[AMAppModel shared] createPlaylist:name isPublic:NO];
    }];
}

@implementation AMAddToPlaylistViewController {
    AMTrack *_track;
    NSArray<AMPlaylist *> *_playlists;
}

- (instancetype)initWithTrack:(AMTrack *)track {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _track = track;
        self.title = AMTr(@"add_to_playlist");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self action:@selector(create)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:AMModelDidChangeNotification object:nil];
    [self reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)reload {
    AMAppModel *m = [AMAppModel shared];
    NSMutableArray *a = [NSMutableArray array];
    for (AMPlaylist *p in m.playlists) if ([m canEditPlaylist:p]) [a addObject:p];
    _playlists = a;
    [self.tableView reloadData];
}

- (void)create { AMPromptCreatePlaylist(self); }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MAX(1, (NSInteger)_playlists.count); }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"p"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"p"];
    if (!_playlists.count) {
        c.textLabel.text = AMTr(@"no_playlists_available");
        c.textLabel.textColor = [UIColor grayColor];
        c.detailTextLabel.text = nil;
        c.accessoryType = UITableViewCellAccessoryNone;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    AMPlaylist *p = _playlists[indexPath.row];
    BOOL has = [p containsTrackId:_track.trackId];
    c.textLabel.text = p.name;
    c.textLabel.textColor = has ? [UIColor grayColor] : [UIColor darkTextColor];
    c.detailTextLabel.text = AMTracksCount(p.songIds.count);
    c.detailTextLabel.textColor = [UIColor grayColor];
    c.accessoryType = has ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.selectionStyle = has ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!_playlists.count) return;
    AMPlaylist *p = _playlists[indexPath.row];
    if ([p containsTrackId:_track.trackId]) return;
    [[AMAppModel shared] addToPlaylist:p track:_track];
    [self amClose];
}

@end

@interface AMAddSongsViewController () <UISearchBarDelegate>
@end

@implementation AMAddSongsViewController {
    AMPlaylist *_playlist;
    NSSet *_existing;
    NSMutableSet<NSNumber *> *_chosen;
    NSArray<AMTrack *> *_all, *_shown;
    NSString *_query;
}

- (instancetype)initWithPlaylist:(AMPlaylist *)playlist existing:(NSSet<NSNumber *> *)existing {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _playlist = playlist;
        _existing = [existing copy];
        _chosen = [NSMutableSet set];
        _query = @"";
        self.title = AMTr(@"add_songs");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"done") style:UIBarButtonItemStyleDone
                                                                              target:self action:@selector(addSelected)];
    UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    bar.placeholder = AMTr(@"search_placeholder");
    bar.delegate = self;
    self.tableView.tableHeaderView = bar;
    self.tableView.rowHeight = [AMTrackCell height];
    NSMutableArray *a = [NSMutableArray array];
    for (AMTrack *t in [AMAppModel shared].tracks) if (![_existing containsObject:@(t.trackId)]) [a addObject:t];
    _all = a;
    [self filter];
}

- (void)filter {
    if (!_query.length) { _shown = _all; }
    else {
        NSMutableArray *a = [NSMutableArray array];
        for (AMTrack *t in _all) if (AMSearchMatches(t.title, _query) || AMSearchMatches(t.artist, _query)) [a addObject:t];
        _shown = a;
    }
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText { _query = searchText ?: @""; [self filter]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }

- (void)addSelected {
    NSMutableArray *chosen = [NSMutableArray array];
    for (AMTrack *t in _all) if ([_chosen containsObject:@(t.trackId)]) [chosen addObject:t];
    if (chosen.count) [[AMAppModel shared] addTracks:chosen toPlaylist:_playlist];
    [self amClose];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MAX(1, (NSInteger)_shown.count); }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!_shown.count) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.textLabel.text = _all.count ? AMTrf(@"search_no_results", _query) : AMTr(@"no_songs_available_to_add");
        c.textLabel.textColor = [UIColor grayColor];
        c.textLabel.numberOfLines = 0;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    AMTrackCell *c = [tableView dequeueReusableCellWithIdentifier:@"t"] ?: [[AMTrackCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"t"];
    AMTrack *t = _shown[indexPath.row];
    [c setTrack:t];
    c.accessoryView = nil;
    c.accessoryType = [_chosen containsObject:@(t.trackId)] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!_shown.count) return;
    NSNumber *tid = @(_shown[indexPath.row].trackId);
    if ([_chosen containsObject:tid]) [_chosen removeObject:tid]; else [_chosen addObject:tid];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - Genre and cover pickers

@interface AMGenrePickerViewController : UITableViewController
- (instancetype)initWithGenre:(NSString *)genre done:(void (^)(NSString *genre))done;
@end

@implementation AMGenrePickerViewController {
    NSString *_genre;
    NSArray<NSString *> *_options;
    void (^_done)(NSString *);
}

- (instancetype)initWithGenre:(NSString *)genre done:(void (^)(NSString *))done {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _genre = genre.length ? genre : AMUntaggedGenre;
        _done = [done copy];
        AMAppModel *m = [AMAppModel shared];
        NSMutableSet *set = [NSMutableSet setWithArray:m.allGenres.count ? m.allGenres : [AMClient defaultGenres]];
        [set addObject:_genre];
        _options = [set.allObjects sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
        self.title = AMTr(@"label_genre");
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _options.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"g"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"g"];
    NSString *g = _options[indexPath.row];
    c.textLabel.text = AMGenreLabel(g);
    c.accessoryType = [g isEqualToString:_genre] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_done) _done(_options[indexPath.row]);
    [self.navigationController popViewControllerAnimated:YES];
}

@end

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

#pragma mark - Metadata form (shared by upload and edit)

typedef NS_ENUM(NSInteger, AMMetaRow) { AMMetaTitle, AMMetaArtist, AMMetaAlbum, AMMetaGenre, AMMetaRowCount };

@interface AMMetadataForm : UITableViewController <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *titleField, *artistField, *albumField;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, strong) NSData *cover;
@property (nonatomic, copy) NSString *coverName;
- (void)fieldsChanged;
@end

@implementation AMMetadataForm

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _titleField = AMMakeFormField(AMTr(@"label_title"));
        _artistField = AMMakeFormField(AMTr(@"label_artist"));
        _albumField = AMMakeFormField([NSString stringWithFormat:@"%@ (%@)", AMTr(@"label_album"), AMTr(@"optional")]);
        for (UITextField *f in @[_titleField, _artistField, _albumField]) {
            f.autocapitalizationType = UITextAutocapitalizationTypeWords;
            f.returnKeyType = UIReturnKeyNext;
            f.delegate = self;
            [f addTarget:self action:@selector(fieldsChanged) forControlEvents:UIControlEventEditingChanged];
        }
        _genre = AMUntaggedGenre;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAddCloseButton(self);
}

- (void)fieldsChanged {}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _titleField) [_artistField becomeFirstResponder];
    else if (textField == _artistField) [_albumField becomeFirstResponder];
    else [textField resignFirstResponder];
    return NO;
}

- (UITableViewCell *)metadataCell:(UITableView *)tableView row:(NSInteger)row {
    switch (row) {
        case AMMetaTitle: return AMFormFieldCell(tableView, AMTr(@"label_title"), _titleField);
        case AMMetaArtist: return AMFormFieldCell(tableView, AMTr(@"label_artist"), _artistField);
        case AMMetaAlbum: return AMFormFieldCell(tableView, AMTr(@"label_album"), _albumField);
        default: {
            UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"v"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"v"];
            c.textLabel.text = AMTr(@"label_genre");
            c.detailTextLabel.text = AMGenreLabel(_genre);
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
    }
}

- (void)pickGenre {
    [self.view endEditing:YES];
    __weak AMMetadataForm *weakSelf = self;
    AMGenrePickerViewController *g = [[AMGenrePickerViewController alloc] initWithGenre:_genre done:^(NSString *genre) {
        weakSelf.genre = genre;
        [weakSelf.tableView reloadData];
    }];
    [self.navigationController pushViewController:g animated:YES];
}

- (void)pickCover {
    [self.view endEditing:YES];
    __weak AMMetadataForm *weakSelf = self;
    [AMCoverPicker pickFrom:self done:^(NSData *jpeg) {
        weakSelf.cover = jpeg;
        weakSelf.coverName = @"cover.jpg";
        [weakSelf.tableView reloadData];
    }];
}

- (UITableViewCell *)valueCell:(UITableView *)tableView title:(NSString *)title value:(NSString *)value {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"v"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"v"];
    c.textLabel.text = title;
    c.detailTextLabel.text = value;
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

@end

#pragma mark - Upload

@interface AMUploadForm : AMMetadataForm <UIDocumentPickerDelegate, MPMediaPickerControllerDelegate>
@end

@implementation AMUploadForm {
    NSData *_music;
    NSString *_musicName;
    BOOL _exporting;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AMTr(@"upload");
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"upload") style:UIBarButtonItemStyleDone
                                                                              target:self action:@selector(upload)];
    [self fieldsChanged];
}

- (void)fieldsChanged {
    self.navigationItem.rightBarButtonItem.enabled = _music && AMTrim(self.titleField.text).length && AMTrim(self.artistField.text).length;
}

- (void)upload {
    if (!_music) return;
    [[AMAppModel shared] uploadTitle:AMTrim(self.titleField.text) artist:AMTrim(self.artistField.text) genre:self.genre
                               album:AMTrim(self.albumField.text) music:_music musicName:_musicName
                               cover:self.cover coverName:self.coverName];
    [self amClose];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : AMMetaRowCount;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) return [self metadataCell:tableView row:indexPath.row];
    if (indexPath.row == 0) {
        NSString *v = _exporting ? @"…" : (_musicName ?: AMTr(@"no_file_selected"));
        return [self valueCell:tableView title:AMTr(@"label_music") value:v];
    }
    return [self valueCell:tableView title:AMTr(@"label_cover_art") value:self.cover ? @"cover.jpg" : AMTr(@"optional")];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        if (indexPath.row == AMMetaGenre) [self pickGenre];
        else [@[self.titleField, self.artistField, self.albumField][indexPath.row] becomeFirstResponder];
        return;
    }
    if (indexPath.row == 0) [self pickMusic]; else [self pickCover];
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
    MPMediaPickerController *mp = [[MPMediaPickerController alloc] initWithMediaTypes:MPMediaTypeMusic];
    mp.allowsPickingMultipleItems = NO;
    mp.delegate = self;
    [self presentViewController:mp animated:YES completion:nil];
}

- (void)gotMusic:(NSData *)data name:(NSString *)name {
    _music = data;
    _musicName = name;
    if (!AMTrim(self.titleField.text).length) self.titleField.text = name.stringByDeletingPathExtension;
    [self fieldsChanged];
    [self.tableView reloadData];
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
    [self.tableView reloadData];
    __weak AMUploadForm *weakSelf = self;
    [export exportAsynchronouslyWithCompletionHandler:^{
        NSData *data = export.status == AVAssetExportSessionStatusCompleted ? [NSData dataWithContentsOfURL:out] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            AMUploadForm *s = weakSelf;
            if (!s) return;
            s->_exporting = NO;
            if (data) {
                if (!AMTrim(s.artistField.text).length && songArtist.length) s.artistField.text = songArtist;
                [s gotMusic:data name:[songTitle stringByAppendingPathExtension:@"m4a"]];
            } else [s.tableView reloadData];
        });
    }];
}

@end

UIViewController *AMMakeUploadViewController(void) { return [AMUploadForm new]; }

#pragma mark - Edit

@interface AMEditForm : AMMetadataForm
@property (nonatomic, strong) AMTrack *track;
@end

static const NSInteger kDeleteSteps = 5;

@implementation AMEditForm

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AMTr(@"edit_metadata");
    self.titleField.text = _track.title;
    self.artistField.text = _track.artist;
    self.albumField.text = _track.album;
    self.genre = _track.genre.length ? _track.genre : AMUntaggedGenre;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"save_changes") style:UIBarButtonItemStyleDone
                                                                              target:self action:@selector(save)];
    [self fieldsChanged];
}

- (void)fieldsChanged {
    self.navigationItem.rightBarButtonItem.enabled = AMTrim(self.titleField.text).length && AMTrim(self.artistField.text).length;
}

- (void)save {
    [[AMAppModel shared] editTrack:_track.trackId title:AMTrim(self.titleField.text) artist:AMTrim(self.artistField.text)
                             genre:self.genre album:AMTrim(self.albumField.text) cover:self.cover coverName:self.coverName];
    [self amClose];
}

- (void)confirmDelete:(NSInteger)step {
    __weak AMEditForm *weakSelf = self;
    NSString *message = AMTr([NSString stringWithFormat:@"delete_confirm_%ld", (long)MIN(MAX(step, 1), kDeleteSteps)]);
    [AMAlert showAlertFrom:self title:AMTr(@"delete_track") message:message buttons:@[
        [AMAlertButton cancel:AMTr(@"close") handler:nil],
        [AMAlertButton destructive:AMTr(@"delete_track") handler:^{
            AMEditForm *s = weakSelf;
            if (!s) return;
            if (step < kDeleteSteps) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf confirmDelete:step + 1];
                });
            } else {
                [[AMAppModel shared] deleteTrack:s.track.trackId];
                [s amClose];
            }
        }]]];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 1 ? AMMetaRowCount : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) return [self metadataCell:tableView row:indexPath.row];
    if (indexPath.section == 0) {
        UITableViewCell *c = [self valueCell:tableView title:AMTr(@"label_cover_art") value:self.cover ? @"cover.jpg" : AMTr(@"keep_current")];
        UIImage *picked = self.cover ? [UIImage imageWithData:self.cover] : nil;
        if (picked) c.imageView.image = AMScaledThumb(picked, NO, [UIScreen mainScreen].scale);
        else AMSetThumbnail(c, [[AMAppModel shared] coverURL:_track], NO);
        return c;
    }
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"del"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"del"];
    c.textLabel.text = AMTr(@"delete_track");
    c.textLabel.textColor = [UIColor redColor];
    c.textLabel.textAlignment = NSTextAlignmentCenter;
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) [self pickCover];
    else if (indexPath.section == 2) [self confirmDelete:1];
    else if (indexPath.row == AMMetaGenre) [self pickGenre];
    else [@[self.titleField, self.artistField, self.albumField][indexPath.row] becomeFirstResponder];
}

@end

UIViewController *AMMakeEditTrackViewController(AMTrack *track) {
    AMEditForm *f = [AMEditForm new];
    f.track = track;
    return f;
}
