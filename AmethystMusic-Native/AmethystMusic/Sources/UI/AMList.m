#import "AMList.h"

@implementation AMItem
+ (instancetype)make:(AMItemKind)kind {
    AMItem *i = [self new];
    i.kind = kind;
    i.enabled = YES;
    return i;
}
+ (instancetype)track:(AMTrack *)track tap:(void (^)(void))tap {
    AMItem *i = [self make:AMItemTrack]; i.track = track; i.tap = tap; return i;
}
+ (instancetype)link:(NSString *)title subtitle:(NSString *)subtitle cover:(NSURL *)cover round:(BOOL)round tap:(void (^)(void))tap {
    AMItem *i = [self make:AMItemLink]; i.title = title; i.subtitle = subtitle; i.cover = cover; i.round = round; i.tap = tap; return i;
}
+ (instancetype)message:(NSString *)text { AMItem *i = [self make:AMItemMessage]; i.title = text; return i; }
+ (instancetype)button:(NSString *)title destructive:(BOOL)destructive tap:(void (^)(void))tap {
    AMItem *i = [self make:AMItemButton]; i.title = title; i.destructive = destructive; i.tap = tap; return i;
}
+ (instancetype)value:(NSString *)title value:(NSString *)value tap:(void (^)(void))tap {
    AMItem *i = [self make:AMItemValue]; i.title = title; i.subtitle = value; i.tap = tap; return i;
}
+ (instancetype)switchItem:(NSString *)title hint:(NSString *)hint on:(BOOL)on toggle:(void (^)(BOOL))toggle {
    AMItem *i = [self make:AMItemSwitch]; i.title = title; i.subtitle = hint; i.on = on; i.toggle = toggle; return i;
}
+ (instancetype)check:(NSString *)title on:(BOOL)on tap:(void (^)(void))tap {
    AMItem *i = [self make:AMItemCheck]; i.title = title; i.on = on; i.tap = tap; return i;
}
@end

@implementation AMListSection
+ (instancetype)title:(NSString *)title {
    AMListSection *s = [self new];
    s.title = title;
    s.items = [NSMutableArray array];
    return s;
}
@end

@interface AMSwitchTarget : NSObject
@property (nonatomic, copy) void (^toggle)(BOOL);
- (void)changed:(UISwitch *)sw;
@end
@implementation AMSwitchTarget
- (void)changed:(UISwitch *)sw { if (self.toggle) self.toggle(sw.on); }
@end

@implementation AMListController {
    NSArray<AMListSection *> *_listSections;
    UISearchBar *_search;
}

- (NSArray<AMListSection *> *)listSections { return _listSections; }

- (NSArray<AMListSection *> *)sections { return @[]; }

- (void)rebuild { _listSections = [[self sections] copy]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    if (self.showsSearch) {
        _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
        _search.placeholder = AMTr(@"search_placeholder");
        _search.delegate = self;
        _search.autocorrectionType = UITextAutocorrectionTypeNo;
        _search.autocapitalizationType = UITextAutocapitalizationTypeNone;
        NSMutableArray *scopes = [NSMutableArray arrayWithObjects:AMTr(@"search_scope_all"), AMTr(@"search_songs_header"),
                                  AMTr(@"search_artists_header"), AMTr(@"search_albums_header"), nil];
        if (self.includePlaylistScope) [scopes addObject:AMTr(@"tab_playlists")];
        _search.scopeButtonTitles = scopes;
        [self syncSearchBar];
        self.tableView.tableHeaderView = _search;
        self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    }
    if (self.refreshable) {
        UIRefreshControl *rc = [UIRefreshControl new];
        [rc addTarget:self action:@selector(pulled:) forControlEvents:UIControlEventValueChanged];
        self.refreshControl = rc;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self syncSearchBar];
}

- (void)pulled:(UIRefreshControl *)rc {
    [self refreshPulled:^{ [rc endRefreshing]; }];
}

- (void)refreshPulled:(void (^)(void))done { [[AMAppModel shared] refresh:done]; }

#pragma mark Search

/// The query is shared by the tabs (like the other apps): show whatever the model has.
- (void)syncSearchBar {
    if (!_search) return;
    AMAppModel *m = [AMAppModel shared];
    if (![_search.text isEqualToString:m.searchQuery]) _search.text = m.searchQuery;
    NSInteger scope = MIN((NSInteger)m.searchScope, (NSInteger)_search.scopeButtonTitles.count - 1);
    if (_search.selectedScopeButtonIndex != scope) _search.selectedScopeButtonIndex = scope;
    BOOL showScopes = m.searchQuery.length > 0 || _search.isFirstResponder;
    if (_search.showsScopeBar != showScopes) {
        _search.showsScopeBar = showScopes;
        [_search sizeToFit];
        self.tableView.tableHeaderView = _search; // re-assign so the table picks up the new height
    }
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:YES animated:YES];
    [self syncSearchBar];
}

- (void)searchBarTextDidEndEditing:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:NO animated:YES];
    [self syncSearchBar];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [AMAppModel shared].searchQuery = searchText ?: @"";
}

- (void)searchBar:(UISearchBar *)searchBar selectedScopeButtonIndexDidChange:(NSInteger)selectedScope {
    [AMAppModel shared].searchScope = (AMSearchScope)selectedScope;
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    [AMAppModel shared].searchQuery = @"";
    searchBar.text = @"";
    [searchBar resignFirstResponder];
}

- (void)setNeedsReload {
    [self syncSearchBar];
    [super setNeedsReload];
}

#pragma mark Results

- (AMItem *)artistItem:(AMSummary *)artist {
    AMAppModel *m = [AMAppModel shared];
    NSString *name = artist.name;
    return [AMItem link:name subtitle:AMTracksCount(artist.trackCount) cover:[m coverURL:artist.coverTrack] round:YES tap:^{
        [[AMAppModel shared].router pushRoute:AMRouteArtist argument:name];
    }];
}

- (AMItem *)albumItem:(AMSummary *)album {
    AMAppModel *m = [AMAppModel shared];
    NSString *name = album.name;
    NSString *sub = [NSString stringWithFormat:@"%@ · %@", AMJoinedArtists(album.coverTrack.artist), AMTracksCount(album.trackCount)];
    return [AMItem link:name subtitle:sub cover:[m coverURL:album.coverTrack] round:NO tap:^{
        [[AMAppModel shared].router pushRoute:AMRouteAlbum argument:name];
    }];
}

- (AMItem *)playlistItem:(AMPlaylist *)playlist {
    AMAppModel *m = [AMAppModel shared];
    NSInteger pid = playlist.playlistId;
    NSString *sub = AMTracksCount(playlist.songIds.count);
    if (playlist.creatorName.length) sub = [NSString stringWithFormat:@"%@ · %@", sub, playlist.creatorName];
    return [AMItem link:playlist.name subtitle:sub cover:[m playlistCovers:playlist limit:1].firstObject round:NO tap:^{
        [[AMAppModel shared] openPlaylist:[[AMAppModel shared] playlistWithId:pid]];
    }];
}

- (NSArray<AMListSection *> *)resultsWithTracks:(NSArray<AMTrack *> *)tracks artists:(NSArray<AMSummary *> *)artists
                                         albums:(NSArray<AMSummary *> *)albums playlists:(NSArray<AMPlaylist *> *)playlists
                                   browsingList:(NSArray<AMTrack *> *)browsingList {
    NSMutableArray *sections = [NSMutableArray array];
    BOOL hasGroups = artists.count || albums.count || playlists.count;
    if (artists.count) {
        AMListSection *s = [AMListSection title:AMTr(@"search_artists_header")];
        for (AMSummary *a in artists) [s.items addObject:[self artistItem:a]];
        [sections addObject:s];
    }
    if (albums.count) {
        AMListSection *s = [AMListSection title:AMTr(@"search_albums_header")];
        for (AMSummary *a in albums) [s.items addObject:[self albumItem:a]];
        [sections addObject:s];
    }
    if (playlists.count) {
        AMListSection *s = [AMListSection title:AMTr(@"tab_playlists")];
        for (AMPlaylist *p in playlists) [s.items addObject:[self playlistItem:p]];
        [sections addObject:s];
    }
    if (tracks.count) {
        AMListSection *s = [AMListSection title:hasGroups ? AMTr(@"search_songs_header") : nil];
        for (AMTrack *t in tracks) {
            [s.items addObject:[AMItem track:t tap:^{ [[AMAppModel shared] playTrack:t browsingList:browsingList]; }]];
        }
        [sections addObject:s];
    }
    if (!sections.count) {
        AMListSection *s = [AMListSection title:nil];
        AMAppModel *m = [AMAppModel shared];
        [s.items addObject:[AMItem message:m.isSearching ? AMTrf(@"search_no_results", m.searchQuery) : AMTr(@"no_tracks_found")]];
        [sections addObject:s];
    }
    return sections;
}

#pragma mark Table

- (AMItem *)itemAt:(NSIndexPath *)ip { return _listSections[ip.section].items[ip.row]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _listSections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _listSections[section].items.count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return _listSections[section].title; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section { return _listSections[section].footer; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMItem *i = [self itemAt:indexPath];
    switch (i.kind) {
        case AMItemTrack: return [AMTrackCell height];
        case AMItemLink: return 60;
        case AMItemSwitch: return i.subtitle.length ? 60 : 44;
        case AMItemMessage: {
            CGFloat w = tableView.bounds.size.width - 40;
            CGFloat h = [i.title boundingRectWithSize:CGSizeMake(w, 400) options:NSStringDrawingUsesLineFragmentOrigin
                                           attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:15]} context:nil].size.height;
            return MAX(60, ceil(h) + 28);
        }
        default: return 44;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMItem *i = [self itemAt:indexPath];
    switch (i.kind) {
        case AMItemTrack: {
            AMTrackCell *c = [tableView dequeueReusableCellWithIdentifier:@"track"] ?: [[AMTrackCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"track"];
            [c setTrack:i.track];
            __weak AMListController *weakSelf = self;
            AMTrack *t = i.track;
            void (^remove)(void) = i.remove;
            c.onMore = ^(UIView *sender) { if (weakSelf) AMShowTrackMenu(weakSelf, t, sender, remove); };
            return c;
        }
        case AMItemLink: {
            AMSubtitleCell *c = [tableView dequeueReusableCellWithIdentifier:@"link"] ?: [[AMSubtitleCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"link"];
            c.textLabel.text = i.title;
            c.detailTextLabel.text = i.subtitle;
            AMSetThumbnail(c, i.cover, i.round);
            return c;
        }
        case AMItemMessage: {
            UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"msg"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"msg"];
            c.textLabel.text = i.title;
            c.textLabel.numberOfLines = 0;
            c.textLabel.font = [UIFont systemFontOfSize:15];
            c.textLabel.textColor = [UIColor grayColor];
            c.textLabel.textAlignment = NSTextAlignmentCenter;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            return c;
        }
        case AMItemButton: {
            UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"btn"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"btn"];
            c.textLabel.text = i.title;
            c.textLabel.textColor = !i.enabled ? [UIColor lightGrayColor] : i.destructive ? [UIColor redColor] : AMNativeTint();
            c.selectionStyle = i.enabled ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
            return c;
        }
        case AMItemValue: {
            UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"val"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"val"];
            c.textLabel.text = i.title;
            c.detailTextLabel.text = i.subtitle;
            c.accessoryType = i.tap ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
            c.selectionStyle = i.tap ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
            return c;
        }
        case AMItemCheck: {
            UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"chk"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chk"];
            c.textLabel.text = i.title;
            c.accessoryType = i.on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
            return c;
        }
        case AMItemSwitch: {
            UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"sw"];
            if (!c) {
                c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"sw"];
                c.selectionStyle = UITableViewCellSelectionStyleNone;
                c.textLabel.adjustsFontSizeToFitWidth = YES;
                c.textLabel.minimumScaleFactor = 0.8;
                c.detailTextLabel.textColor = [UIColor grayColor];
                c.detailTextLabel.numberOfLines = 2;
                UISwitch *sw = [UISwitch new];
                AMSwitchTarget *target = [AMSwitchTarget new];
                [sw addTarget:target action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
                objc_setAssociatedObject(sw, "target", target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                c.accessoryView = sw;
            }
            c.textLabel.text = i.title;
            c.detailTextLabel.text = i.subtitle;
            UISwitch *sw = (UISwitch *)c.accessoryView;
            sw.on = i.on;
            sw.enabled = i.enabled;
            ((AMSwitchTarget *)objc_getAssociatedObject(sw, "target")).toggle = i.toggle;
            return c;
        }
    }
    return [UITableViewCell new];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AMItem *i = [self itemAt:indexPath];
    if (i.enabled && i.tap) i.tap();
}

#pragma mark Editing

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    AMItem *i = [self itemAt:indexPath];
    return i.remove != nil || (tableView.editing && _listSections[indexPath.section].moved != nil && i.kind == AMItemTrack);
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self itemAt:indexPath].remove ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

- (NSString *)tableView:(UITableView *)tableView titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
    return AMTr(@"remove_track");
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    AMItem *i = [self itemAt:indexPath];
    if (editingStyle == UITableViewCellEditingStyleDelete && i.remove) i.remove();
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return _listSections[indexPath.section].moved != nil && [self itemAt:indexPath].kind == AMItemTrack;
}

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    if (to.section != from.section) {
        NSInteger last = (NSInteger)_listSections[from.section].items.count - 1;
        return [NSIndexPath indexPathForRow:to.section < from.section ? 0 : last inSection:from.section];
    }
    // Only among track rows (not onto a button or message row).
    NSArray<AMItem *> *items = _listSections[from.section].items;
    NSInteger row = to.row;
    while (row > 0 && items[row].kind != AMItemTrack) row--;
    return [NSIndexPath indexPathForRow:row inSection:from.section];
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    AMListSection *s = _listSections[from.section];
    AMItem *i = s.items[from.row];
    [s.items removeObjectAtIndex:from.row];
    [s.items insertObject:i atIndex:to.row];
    if (s.moved) s.moved(s.items);
}

@end
