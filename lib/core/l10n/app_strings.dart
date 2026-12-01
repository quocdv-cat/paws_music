enum AppLanguage { en, vi }

class AppStrings {
  final AppLanguage language;
  final String appTitle;
  final String navHome;
  final String navExplore;
  final String navLibrary;
  final String navPlaylists;
  final String navFavorites;
  final String navSettings;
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
  final String drivingMode;
  final String speedAndPitch;
  final String audioQuality;
  final String sleepTimer;
  final String lyrics;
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
        appTitle = 'Paws Music',
        navHome = 'Home',
        navExplore = 'Explore',
        navLibrary = 'Library',
        navPlaylists = 'Playlists',
        navFavorites = 'Favorites',
        navSettings = 'Settings',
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
        drivingMode = 'Driving Mode',
        speedAndPitch = 'Speed & Pitch',
        audioQuality = 'Audio Quality',
        sleepTimer = 'Sleep Timer',
        lyrics = 'Lyrics',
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
            'This version is no longer supported. Please update to continue using Paws Music.',
        downloadingUpdate = 'Downloading update...',
        verifyingApk = 'Verifying SHA-256 checksum & APK signature...',
        readyToInstall = 'Update verified and ready to install',
        installNow = 'Install Now',
        permissionRequiredTitle = 'Install Permission Required',
        permissionRequiredBody =
            'Allow Paws Music to install unknown apps in Android Settings to finish updating without losing your data.',
        openSettings = 'Open Settings',
        retry = 'Retry',
        cancel = 'Cancel',
        close = 'Close',
        updateSourceUrl = 'Update Manifest URL';

  const AppStrings.vi()
      : language = AppLanguage.vi,
        appTitle = 'Paws Music',
        navHome = 'Trang chủ',
        navExplore = 'Khám phá',
        navLibrary = 'Thư viện',
        navPlaylists = 'Playlist',
        navFavorites = 'Yêu thích',
        navSettings = 'Cài đặt',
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
        drivingMode = 'Chế độ lái xe',
        speedAndPitch = 'Tốc độ & Cao độ',
        audioQuality = 'Chất lượng âm thanh',
        sleepTimer = 'Hẹn giờ tắt',
        lyrics = 'Lời bài hát',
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
            'Vui lòng bật "Cho phép cài đặt ứng dụng không rõ nguồn gốc" cho Paws Music để cập nhật đè mà không mất dữ liệu.',
        openSettings = 'Mở Cài đặt',
        retry = 'Thử lại',
        cancel = 'Hủy',
        close = 'Đóng',
        updateSourceUrl = 'URL Manifest cập nhật';
}
