enum AppLanguage { en, vi }

class AppStrings {
  final AppLanguage language;
  final String appTitle;
  final String navHome;
  final String navExplore;
  final String navNew;
  final String navRadio;
  final String navLibrary;
  final String navSearch;
  final String radioTitle;
  final String radioSubtitle;
  final String ytmRadioMixes;
  final String ytmRadioMixesSub;
  final String liveInternetRadio;
  final String liveBadge;
  final String addCustomStream;
  final String customStreamDialogTitle;
  final String stationNameLabel;
  final String stationGenreLabel;
  final String streamUrlLabel;
  final String addStationAction;
  final String invalidStreamUrl;
  final String stationNameRequired;
  final String customBadge;
  final String nowStreaming;
  final String radioStationAdded;
  final String searchTitle;
  final String filterYouTubeMusic;
  final String recentSearches;
  final String clearAll;
  final String browseGenres;
  final String noGenresYet;
  final String albumsAndSingles;
  final String musicVideos;
  final String moodsAndGenres;
  final String libraryHeaderUpper;
  final String itemsCountWord;
  final String filterAll;
  final String filterPlaylists;
  final String filterArtists;
  final String filterAlbums;
  final String filterSongs;
  final String searchInLibrary;
  final String artistsYouFollow;
  final String localFiles;
  final String localFilesAccessibleCountSingular;
  final String localFilesAccessibleCount;
  final String localFilesAccessOffCount;
  final String localFilesAccessCheckingCount;
  final String localFilesAccessUnknownCount;
  final String localFilesAccessOffTitle;
  final String localFilesCheckingAccessTitle;
  final String localFilesAccessUnavailableTitle;
  final String localFilesAccessSavedMessageSingular;
  final String localFilesAccessSavedMessage;
  final String localFilesAccessUnknownMessage;
  final String localFilesGrantAndRescan;
  final String downloadedSongs;
  final String navPlaylists;
  final String navFavorites;
  final String navSettings;
  final String listenAgain;
  final String musicForYou;
  final String onThisDevice;
  final String notSignedIn;
  final String playlistsCountWord;
  final String moodWorkout;
  final String moodRelax;
  final String moodEnergize;
  final String moodParty;
  final String moodFocus;
  final String settingsPlaybackSub;
  final String settingsEqualizerTitle;
  final String settingsEqualizerSub;
  final String settingsGlassTitle;
  final String settingsGlassSub;
  final String settingsStorageTitle;
  final String settingsStorageSub;
  final String settingsAppTitle;
  final String settingsAppSub;
  final String settingsAboutTitle;
  final String settingsAboutSub;
  final String greetingMorning;
  final String greetingAfternoon;
  final String greetingEvening;
  final String homeSubtitle;
  final String continueListening;
  final String recentlyPlayed;
  final String recentlyAdded;
  final String favorites;
  final String mostPlayed;
  final String exploreTitle;
  final String tabYouTubeMusic;
  final String tabDiscover;
  final String tabYtmLibrary;
  final String ytmSearchHint;
  final String quickPicks;
  final String ytmAccountSection;
  final String ytmSignIn;
  final String ytmSignInSubtitle;
  final String ytmSignOut;
  final String ytmSignedInAs;
  final String ytmLikedSongs;
  final String ytmYourPlaylists;
  final String ytmForYou;
  final String ytmSignInWithCookie;
  final String ytmQuickPicks;
  final String upNext;
  final String relatedTracks;
  final String seeAll;
  final String playAll;
  final String shuffleAll;
  final String searchHint;
  final String scanLocalMusic;
  final String history;
  final String playNow;
  final String playNext;
  final String addToQueue;
  final String startRadio;
  final String downloadLocal;
  final String addToPlaylist;
  final String nowPlaying;
  final String speedAndPitch;
  final String audioQuality;
  final String sleepTimer;
  final String lyrics;
  final String lyricsTabTitle;
  final String queueTabTitle;
  final String effectsTabTitle;
  final String creditsTabTitle;
  final String fetchFromLrcLib;
  final String lyricsDelayOffset;
  final String tapToSync;
  final String settingsTitle;
  final String appearanceSection;
  final String themeMode;
  final String languageLabel;
  final String pureBlackOled;
  final String pureBlackOledDesc;
  final String liquidGlassUi;
  final String liquidGlassUiDesc;
  final String glassBlur;
  final String glassOpacity;
  final String playbackSection;
  final String resumePlayback;
  final String autoPlay;
  final String rememberQueue;
  final String defaultShuffle;
  final String defaultRepeatMode;
  final String equalizerEffects;
  final String appUpdateSection;
  final String checkForUpdates;
  final String checkingForUpdates;
  final String upToDate;
  final String updateAvailable;
  final String updateNow;
  final String later;
  final String mandatoryUpdateBadge;
  final String mandatoryUpdateNote;
  final String downloadingUpdate;
  final String verifyingApk;
  final String readyToInstall;
  final String installNow;
  final String permissionRequiredTitle;
  final String permissionRequiredBody;
  final String openSettings;
  final String retry;
  final String cancel;
  final String close;
  final String updateSourceUrl;

  factory AppStrings.of(AppLanguage lang) {
    return switch (lang) {
      AppLanguage.en => const AppStrings.en(),
      AppLanguage.vi => const AppStrings.vi(),
    };
  }

  const AppStrings.en()
      : language = AppLanguage.en,
        appTitle = 'Pawse',
        navHome = 'Home',
        navExplore = 'Explore',
        navLibrary = 'Library',
        navSearch = 'Search',
        navPlaylists = 'Playlists',
        navFavorites = 'Favorites',
        navSettings = 'Settings',
        listenAgain = 'Listen again',
        musicForYou = 'Music for you',
        onThisDevice = 'On This Device',
        notSignedIn = 'Not signed in',
        playlistsCountWord = 'playlists',
        moodWorkout = 'Workout',
        moodRelax = 'Relax',
        moodEnergize = 'Energize',
        moodParty = 'Party',
        moodFocus = 'Focus',
        settingsPlaybackSub = 'Music source, quality & playback behavior',
        settingsEqualizerTitle = 'Equalizer',
        settingsEqualizerSub = 'Custom EQ curves & audio effects',
        settingsGlassTitle = 'Glass',
        settingsGlassSub = 'Theme, OLED black & liquid glass',
        settingsStorageTitle = 'Downloads, storage',
        settingsStorageSub = 'On-device library, scan & backup',
        settingsAppTitle = 'App',
        settingsAppSub = 'Language, stats, permissions & links',
        settingsAboutTitle = 'About',
        settingsAboutSub = 'Version, formats, licenses & developer',
        greetingMorning = 'Good morning',
        greetingAfternoon = 'Good afternoon',
        greetingEvening = 'Good evening',
        homeSubtitle = 'What do you want to listen to?',
        continueListening = 'Continue Listening',
        recentlyPlayed = 'Recently Played',
        recentlyAdded = 'Recently Added',
        favorites = 'Favorites',
        mostPlayed = 'Most Played',
        exploreTitle = 'Explore',
        tabYouTubeMusic = 'YouTube Music',
        tabDiscover = 'Discover',
        tabYtmLibrary = 'YTM Library',
        ytmSearchHint = 'Search songs, artists on YouTube Music...',
        quickPicks = 'Quick Picks',
        ytmAccountSection = 'YouTube Music Account',
        ytmSignIn = 'Sign in to YouTube Music',
        ytmSignInSubtitle =
            'Sign in directly with Google to access your Liked Songs, playlists & personalized picks',
        ytmSignOut = 'Sign Out',
        ytmSignedInAs = 'Signed in as',
        ytmLikedSongs = 'Liked Songs',
        ytmYourPlaylists = 'Your Playlists',
        ytmForYou = 'For You',
        ytmSignInWithCookie = 'Import Cookie Manually',
        ytmQuickPicks = 'YouTube Music Picks',
        upNext = 'Up Next',
        relatedTracks = 'Related',
        seeAll = 'See all',
        playAll = 'Play all',
        shuffleAll = 'Shuffle',
        searchHint = 'Search songs, artists, albums...',
        scanLocalMusic = 'Scan Local Music',
        history = 'History',
        playNow = 'Play Now',
        playNext = 'Play Next',
        addToQueue = 'Add to Queue',
        startRadio = 'Start Radio',
        downloadLocal = 'Download to Library',
        addToPlaylist = 'Add to Playlist',
        nowPlaying = 'Now Playing',
        speedAndPitch = 'Speed & Pitch',
        audioQuality = 'Audio Quality',
        sleepTimer = 'Sleep Timer',
        lyrics = 'Lyrics',
        lyricsTabTitle = 'Lyrics',
        queueTabTitle = 'Queue',
        effectsTabTitle = 'Effects',
        creditsTabTitle = 'Credits',
        fetchFromLrcLib = 'Auto-fetch from LrcLib',
        lyricsDelayOffset = 'Lyrics Delay (Bluetooth)',
        tapToSync = 'Tap-to-Sync timestamps',
        settingsTitle = 'Settings',
        appearanceSection = 'Appearance',
        themeMode = 'Theme Mode',
        languageLabel = 'Language',
        pureBlackOled = 'Pure Black (OLED)',
        pureBlackOledDesc = 'True #000000 background for AMOLED screens in dark mode',
        liquidGlassUi = 'Liquid Glass UI',
        liquidGlassUiDesc = 'Frosted translucent glass surfaces on player & bars',
        glassBlur = 'Glass Blur',
        glassOpacity = 'Glass Tint Opacity',
        playbackSection = 'Playback',
        resumePlayback = 'Resume Playback',
        autoPlay = 'Auto Play',
        rememberQueue = 'Remember Queue',
        defaultShuffle = 'Default Shuffle',
        defaultRepeatMode = 'Default Repeat Mode',
        equalizerEffects = 'Equalizer & Audio Effects',
        appUpdateSection = 'App Update',
        checkForUpdates = 'Check for Updates',
        checkingForUpdates = 'Checking for updates...',
        upToDate = 'You are using the latest version',
        updateAvailable = 'New version available',
        updateNow = 'Update Now',
        later = 'Later',
        mandatoryUpdateBadge = 'Required Update',
        mandatoryUpdateNote =
            'This version is no longer supported. Please update to continue using Pawse.',
        downloadingUpdate = 'Downloading update...',
        verifyingApk = 'Verifying SHA-256 checksum & APK signature...',
        readyToInstall = 'Update verified and ready to install',
        installNow = 'Install Now',
        permissionRequiredTitle = 'Install Permission Required',
        permissionRequiredBody =
            'Allow Pawse to install unknown apps in Android Settings to finish updating without losing your data.',
        openSettings = 'Open Settings',
        retry = 'Retry',
        cancel = 'Cancel',
        close = 'Close',
        updateSourceUrl = 'Update Manifest URL',
        navNew = 'New',
        navRadio = 'Radio',
        radioTitle = 'Radio',
        radioSubtitle = 'Stations, mixes & live streams',
        ytmRadioMixes = 'YouTube Music Mixes',
        ytmRadioMixesSub = 'Mood & artist radio queues',
        liveInternetRadio = 'Live Internet Radio',
        liveBadge = 'LIVE',
        addCustomStream = 'Add Stream URL',
        customStreamDialogTitle = 'Add Custom Radio Stream',
        stationNameLabel = 'Station Name',
        stationGenreLabel = 'Genre / Tag',
        streamUrlLabel = 'Stream URL (http/https)',
        addStationAction = 'Add Station',
        invalidStreamUrl = 'Enter a valid http:// or https:// stream URL',
        stationNameRequired = 'Please enter a station name',
        customBadge = 'CUSTOM',
        nowStreaming = 'Streaming',
        radioStationAdded = 'Added radio station',
        searchTitle = 'Search',
        filterYouTubeMusic = 'YouTube Music',
        recentSearches = 'Recent Searches',
        clearAll = 'Clear all',
        browseGenres = 'Browse Genres',
        noGenresYet = 'No music genres in library yet.',
        albumsAndSingles = 'Albums and singles',
        musicVideos = 'Music videos',
        moodsAndGenres = 'Moods & genres',
        libraryHeaderUpper = 'LIBRARY',
        itemsCountWord = 'items',
        filterAll = 'All',
        filterPlaylists = 'Playlists',
        filterArtists = 'Artists',
        filterAlbums = 'Albums',
        filterSongs = 'Songs',
        searchInLibrary = 'Search in library',
        artistsYouFollow = 'Artists you follow',
        localFiles = 'Local files',
        localFilesAccessibleCountSingular = '{count} song',
        localFilesAccessibleCount = '{count} songs',
        localFilesAccessOffCount = '{count} saved · access off',
        localFilesAccessCheckingCount = '{count} saved · checking access',
        localFilesAccessUnknownCount = '{count} saved · access unknown',
        localFilesAccessOffTitle = 'MediaStore access is off',
        localFilesCheckingAccessTitle = 'Checking music access',
        localFilesAccessUnavailableTitle = 'Unable to check music access',
        localFilesAccessSavedMessageSingular =
            '{count} song saved. Your library data is kept, but current device file availability cannot be verified until music access is restored.',
        localFilesAccessSavedMessage =
            '{count} songs saved. Your library data is kept, but current device file availability cannot be verified until music access is restored.',
        localFilesAccessUnknownMessage =
            'Your saved library data is kept. Grant music access and rescan to check which device files are currently available.',
        localFilesGrantAndRescan = 'Grant access and rescan',
        downloadedSongs = 'Downloaded songs';

  const AppStrings.vi()
      : language = AppLanguage.vi,
        appTitle = 'Pawse',
        navHome = 'Trang chủ',
        navExplore = 'Khám phá',
        navLibrary = 'Thư viện',
        navSearch = 'Tìm kiếm',
        navPlaylists = 'Playlist',
        navFavorites = 'Yêu thích',
        navSettings = 'Cài đặt',
        listenAgain = 'Nghe lại',
        musicForYou = 'Gợi ý cho bạn',
        onThisDevice = 'Nhạc trên máy',
        notSignedIn = 'Chưa đăng nhập',
        playlistsCountWord = 'danh sách phát',
        moodWorkout = 'Tập thể dục',
        moodRelax = 'Thư giãn',
        moodEnergize = 'Nạp năng lượng',
        moodParty = 'Tiệc tùng',
        moodFocus = 'Tập trung',
        settingsPlaybackSub = 'Nguồn nhạc, chất lượng và cách phát',
        settingsEqualizerTitle = 'Bộ cân bằng',
        settingsEqualizerSub = 'Đường cong EQ & hiệu ứng âm thanh',
        settingsGlassTitle = 'Kính',
        settingsGlassSub = 'Chủ đề màu, OLED & độ mờ kính',
        settingsStorageTitle = 'Tải xuống, bộ nhớ',
        settingsStorageSub = 'Quét nhạc trên máy, thư mục & sao lưu',
        settingsAppTitle = 'Ứng dụng',
        settingsAppSub = 'Ngôn ngữ, thống kê, quyền & liên kết',
        settingsAboutTitle = 'Giới thiệu',
        settingsAboutSub = 'Phiên bản, định dạng, giấy phép & nhà phát triển',
        greetingMorning = 'Chào buổi sáng',
        greetingAfternoon = 'Chào buổi chiều',
        greetingEvening = 'Chào buổi tối',
        homeSubtitle = 'Hôm nay bạn muốn nghe gì?',
        continueListening = 'Nghe tiếp',
        recentlyPlayed = 'Nghe gần đây',
        recentlyAdded = 'Mới thêm',
        favorites = 'Yêu thích',
        mostPlayed = 'Nghe nhiều nhất',
        exploreTitle = 'Khám phá',
        tabYouTubeMusic = 'YouTube Music',
        tabDiscover = 'Khám phá',
        tabYtmLibrary = 'Thư viện YTM',
        ytmSearchHint = 'Tìm bài hát, nghệ sĩ trên YouTube Music...',
        quickPicks = 'Gợi ý nhanh',
        ytmAccountSection = 'Tài khoản YouTube Music',
        ytmSignIn = 'Đăng nhập YouTube Music',
        ytmSignInSubtitle =
            'Đăng nhập trực tiếp bằng Google để nghe Nhạc đã thích, playlist & gợi ý cá nhân',
        ytmSignOut = 'Đăng xuất',
        ytmSignedInAs = 'Đang đăng nhập',
        ytmLikedSongs = 'Bài hát đã thích',
        ytmYourPlaylists = 'Playlist của bạn',
        ytmForYou = 'Dành cho bạn',
        ytmSignInWithCookie = 'Nhập Cookie thủ công',
        ytmQuickPicks = 'Gợi ý YouTube Music',
        upNext = 'Tiếp theo',
        relatedTracks = 'Liên quan',
        seeAll = 'Xem tất cả',
        playAll = 'Phát tất cả',
        shuffleAll = 'Trộn bài',
        searchHint = 'Tìm bài hát, nghệ sĩ, album...',
        scanLocalMusic = 'Quét nhạc trên máy',
        history = 'Lịch sử',
        playNow = 'Phát ngay',
        playNext = 'Phát tiếp theo',
        addToQueue = 'Thêm vào hàng đợi',
        startRadio = 'Tạo Radio tương tự',
        downloadLocal = 'Tải về thư viện',
        addToPlaylist = 'Thêm vào Playlist',
        nowPlaying = 'Đang phát',
        speedAndPitch = 'Tốc độ & Cao độ',
        audioQuality = 'Chất lượng âm thanh',
        sleepTimer = 'Hẹn giờ tắt',
        lyrics = 'Lời bài hát',
        lyricsTabTitle = 'Lời bài hát',
        queueTabTitle = 'Hàng đợi',
        effectsTabTitle = 'Hiệu ứng',
        creditsTabTitle = 'Ghi công',
        fetchFromLrcLib = 'Tự tìm lời qua LrcLib',
        lyricsDelayOffset = 'Độ trễ lời (Bluetooth)',
        tapToSync = 'Đồng bộ lời thủ công',
        settingsTitle = 'Cài đặt',
        appearanceSection = 'Giao diện',
        themeMode = 'Chế độ màu',
        languageLabel = 'Ngôn ngữ',
        pureBlackOled = 'Đen thuần (OLED)',
        pureBlackOledDesc = 'Nền #000000 tiết kiệm pin cho màn hình AMOLED',
        liquidGlassUi = 'Giao diện Kính mờ',
        liquidGlassUiDesc = 'Hiệu ứng kính mờ trong suốt cho trình phát & thanh điều hướng',
        glassBlur = 'Độ mờ kính',
        glassOpacity = 'Độ trong suốt kính',
        playbackSection = 'Phát nhạc',
        resumePlayback = 'Tiếp tục phát',
        autoPlay = 'Tự động phát',
        rememberQueue = 'Nhớ hàng đợi',
        defaultShuffle = 'Mặc định phát ngẫu nhiên',
        defaultRepeatMode = 'Chế độ lặp mặc định',
        equalizerEffects = 'Equalizer & Hiệu ứng âm thanh',
        appUpdateSection = 'Cập nhật ứng dụng',
        checkForUpdates = 'Kiểm tra cập nhật',
        checkingForUpdates = 'Đang kiểm tra cập nhật...',
        upToDate = 'Bạn đang sử dụng phiên bản mới nhất',
        updateAvailable = 'Có phiên bản mới',
        updateNow = 'Cập nhật ngay',
        later = 'Để sau',
        mandatoryUpdateBadge = 'Cập nhật bắt buộc',
        mandatoryUpdateNote =
            'Phiên bản hiện tại không còn được hỗ trợ. Vui lòng cập nhật để tiếp tục sử dụng.',
        downloadingUpdate = 'Đang tải bản cập nhật...',
        verifyingApk = 'Đang xác minh SHA-256 & chữ ký APK...',
        readyToInstall = 'Bản cập nhật đã xác minh, sẵn sàng cài đặt',
        installNow = 'Cài đặt ngay',
        permissionRequiredTitle = 'Cần cấp quyền cài đặt APK',
        permissionRequiredBody =
            'Vui lòng bật "Cho phép cài đặt ứng dụng không rõ nguồn gốc" cho Pawse để cập nhật đè mà không mất dữ liệu.',
        openSettings = 'Mở Cài đặt',
        retry = 'Thử lại',
        cancel = 'Hủy',
        close = 'Đóng',
        updateSourceUrl = 'URL Manifest cập nhật',
        navNew = 'Mới',
        navRadio = 'Radio',
        radioTitle = 'Radio',
        radioSubtitle = 'Đài phát, mix nhạc & trực tuyến',
        ytmRadioMixes = 'Mix từ YouTube Music',
        ytmRadioMixesSub = 'Danh sách phát theo tâm trạng & nghệ sĩ',
        liveInternetRadio = 'Đài Radio trực tuyến',
        liveBadge = 'TRỰC TIẾP',
        addCustomStream = 'Thêm URL phát',
        customStreamDialogTitle = 'Thêm đài Radio tùy chỉnh',
        stationNameLabel = 'Tên đài',
        stationGenreLabel = 'Thể loại / Nhãn',
        streamUrlLabel = 'URL phát (http/https)',
        addStationAction = 'Thêm đài',
        invalidStreamUrl = 'Nhập URL http:// hoặc https:// hợp lệ',
        stationNameRequired = 'Vui lòng nhập tên đài',
        customBadge = 'TỰ THÊM',
        nowStreaming = 'Đang phát',
        radioStationAdded = 'Đã thêm đài radio',
        searchTitle = 'Tìm kiếm',
        filterYouTubeMusic = 'YouTube Music',
        recentSearches = 'Tìm kiếm gần đây',
        clearAll = 'Xóa tất cả',
        browseGenres = 'Khám phá thể loại',
        noGenresYet = 'Chưa có thể loại nhạc nào trong thư viện.',
        albumsAndSingles = 'Đĩa nhạc và đĩa đơn',
        musicVideos = 'Video nhạc',
        moodsAndGenres = 'Tâm trạng & thể loại',
        libraryHeaderUpper = 'THƯ VIỆN',
        itemsCountWord = 'mục',
        filterAll = 'Tất cả',
        filterPlaylists = 'Danh sách phát',
        filterArtists = 'Nghệ sĩ',
        filterAlbums = 'Album',
        filterSongs = 'Bài hát',
        searchInLibrary = 'Tìm trong thư viện',
        artistsYouFollow = 'Nghệ sĩ bạn theo dõi',
        localFiles = 'Tệp trên máy',
        localFilesAccessibleCountSingular = '{count} bài hát',
        localFilesAccessibleCount = '{count} bài hát',
        localFilesAccessOffCount = '{count} bài đã lưu · quyền truy cập đã tắt',
        localFilesAccessCheckingCount = '{count} bài đã lưu · đang kiểm tra quyền',
        localFilesAccessUnknownCount = '{count} bài đã lưu · chưa xác định quyền',
        localFilesAccessOffTitle = 'Đã tắt quyền truy cập MediaStore',
        localFilesCheckingAccessTitle = 'Đang kiểm tra quyền truy cập nhạc',
        localFilesAccessUnavailableTitle = 'Không thể kiểm tra quyền truy cập nhạc',
        localFilesAccessSavedMessageSingular =
            '{count} bài hát đã lưu. Dữ liệu thư viện vẫn được giữ, nhưng chưa thể xác nhận các tệp nhạc trên thiết bị còn truy cập được cho đến khi cấp lại quyền.',
        localFilesAccessSavedMessage =
            '{count} bài hát đã lưu. Dữ liệu thư viện vẫn được giữ, nhưng chưa thể xác nhận các tệp nhạc trên thiết bị còn truy cập được cho đến khi cấp lại quyền.',
        localFilesAccessUnknownMessage =
            'Dữ liệu thư viện đã lưu vẫn được giữ. Hãy cấp quyền truy cập nhạc và quét lại để kiểm tra các tệp hiện có trên thiết bị.',
        localFilesGrantAndRescan = 'Cấp quyền và quét lại',
        downloadedSongs = 'Bài hát đã tải xuống';
}
