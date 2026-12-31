import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart' show XFile;

/// Reusable [PlatformFile] fake matching `file_picker_platform_interface` 4.x
/// (`file_picker` 13.x), including nullable [length] (`Future<int?>`).
final class FakePlatformFile extends PlatformFile {
  FakePlatformFile({
    required this.name,
    required this.uri,
    this._xFile,
    this._lengthSyncValue,
    this._lengthProvider,
    this._bytes,
    this._forceNullLength = false,
  }) : _file = null;

  factory FakePlatformFile.fromFile(
    File file, {
    String? nameOverride,
    int? lengthOverride,
    bool forceNullLength = false,
  }) {
    return FakePlatformFile._fromFile(
      file: file,
      name: nameOverride ?? p.basename(file.path),
      uri: file.uri,
      lengthSyncValue: lengthOverride,
      forceNullLength: forceNullLength,
    );
  }

  FakePlatformFile._fromFile({
    required File file,
    required this.name,
    required this.uri,
    this._lengthSyncValue,
    this._forceNullLength = false,
  }) : _file = file,
       _xFile = XFile(file.path, name: name),
       _lengthProvider = null,
       _bytes = null;

  final File? _file;
  final XFile? _xFile;
  final int? _lengthSyncValue;
  final Future<int?> Function()? _lengthProvider;
  final Uint8List? _bytes;
  final bool _forceNullLength;

  @override
  final String name;

  @override
  final Uri uri;

  @override
  XFile get xFile {
    final existing = _xFile;
    if (existing != null) return existing;
    if (_file != null) return XFile(_file.path, name: name);
    if (uri.scheme == 'file') return XFile(uri.toFilePath(), name: name);
    final data = _bytes;
    if (data != null) return XFile.fromData(data, name: name);
    return XFile(uri.toString(), name: name);
  }

  @override
  int? lengthSync() {
    if (_forceNullLength) return null;
    if (_lengthSyncValue != null) return _lengthSyncValue;
    if (_bytes != null) return _bytes.length;
    final localFile = _resolveLocalFile();
    if (localFile != null) {
      try {
        return localFile.existsSync() ? localFile.lengthSync() : null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  @override
  Future<int?> length() async {
    if (_forceNullLength) return null;
    final provider = _lengthProvider;
    if (provider != null) return provider();
    if (_lengthSyncValue != null) return _lengthSyncValue;
    if (_bytes != null) return _bytes.length;
    final localFile = _resolveLocalFile();
    if (localFile != null) {
      try {
        return await localFile.length();
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  @override
  Future<Uint8List> readAsBytes() async {
    final data = _bytes;
    if (data != null) return data;
    final localFile = _resolveLocalFile();
    if (localFile != null) return localFile.readAsBytes();
    return xFile.readAsBytes();
  }

  @override
  Stream<Uint8List> readAsByteStream() {
    final data = _bytes;
    if (data != null) return Stream<Uint8List>.value(data);
    final localFile = _resolveLocalFile();
    if (localFile != null) {
      return localFile.openRead().map(Uint8List.fromList);
    }
    return xFile.openRead();
  }

  File? _resolveLocalFile() {
    if (_file != null) return _file;
    if (uri.scheme == 'file') return File(uri.toFilePath());
    return null;
  }
}

/// Recorded invocation arguments captured by [FakeFilePickerPlatform].
final class FakeFilePickerCall {
  const FakeFilePickerCall({
    required this.method,
    this.dialogTitle,
    this.initialDirectory,
    this.type = FileType.any,
    this.allowedExtensions,
    this.compressionQuality = 0,
    this.androidOptions = const AndroidOptions(),
    this.darwinOptions = const DarwinOptions(),
    this.windowsOptions = const WindowsOptions(),
    this.linuxOptions = const LinuxOptions(),
    this.webOptions = const WebOptions(),
  });

  final String method;
  final String? dialogTitle;
  final String? initialDirectory;
  final FileType type;
  final List<String>? allowedExtensions;
  final int compressionQuality;
  final AndroidOptions androidOptions;
  final DarwinOptions darwinOptions;
  final WindowsOptions windowsOptions;
  final LinuxOptions linuxOptions;
  final WebOptions webOptions;
}

/// Shared [FilePickerPlatform] fake implementing exact
/// `file_picker_platform_interface` 4.5.0 signatures for tests.
class FakeFilePickerPlatform extends FilePickerPlatform {
  FakeFilePickerPlatform([
    List<PlatformFile> files = const <PlatformFile>[],
    this.error,
  ]) : files = List<PlatformFile>.from(files);

  List<PlatformFile> files;
  Object? error;
  Uri? directoryUri;
  String? directoryPath;
  bool emitLoadingStatus = false;

  final List<FakeFilePickerCall> pickCalls = <FakeFilePickerCall>[];
  int clearTemporaryFilesCalls = 0;

  /// Installs this fake as [FilePickerPlatform.instance] and returns a
  /// callback that restores the previous platform instance.
  void Function() install() {
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = this;
    return () => FilePickerPlatform.instance = previous;
  }

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    pickCalls.add(
      FakeFilePickerCall(
        method: 'pickFiles',
        dialogTitle: dialogTitle,
        initialDirectory: initialDirectory,
        type: type,
        allowedExtensions: allowedExtensions == null
            ? null
            : List<String>.unmodifiable(allowedExtensions),
        compressionQuality: compressionQuality,
        androidOptions: androidOptions,
        darwinOptions: darwinOptions,
        windowsOptions: windowsOptions,
        linuxOptions: linuxOptions,
        webOptions: webOptions,
      ),
    );
    if (emitLoadingStatus) {
      onFileLoading?.call(FilePickerStatus.picking);
    }
    try {
      final err = error;
      if (err != null) throw err;
      return List<PlatformFile>.unmodifiable(files);
    } finally {
      if (emitLoadingStatus) {
        onFileLoading?.call(FilePickerStatus.done);
      }
    }
  }

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    pickCalls.add(
      FakeFilePickerCall(
        method: 'pickFile',
        dialogTitle: dialogTitle,
        initialDirectory: initialDirectory,
        type: type,
        allowedExtensions: allowedExtensions == null
            ? null
            : List<String>.unmodifiable(allowedExtensions),
        compressionQuality: compressionQuality,
        androidOptions: androidOptions,
        darwinOptions: darwinOptions,
        windowsOptions: windowsOptions,
        linuxOptions: linuxOptions,
        webOptions: webOptions,
      ),
    );
    if (emitLoadingStatus) {
      onFileLoading?.call(FilePickerStatus.picking);
    }
    try {
      final err = error;
      if (err != null) throw err;
      return files.isEmpty ? null : files.first;
    } finally {
      if (emitLoadingStatus) {
        onFileLoading?.call(FilePickerStatus.done);
      }
    }
  }

  @override
  Future<Uri?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final err = error;
    if (err != null) throw err;
    if (directoryUri != null) return directoryUri;
    final path = directoryPath;
    return path == null ? null : Uri.directory(path);
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final err = error;
    if (err != null) throw err;
    return directoryPath;
  }

  @override
  Future<void> clearTemporaryFiles() async {
    clearTemporaryFilesCalls++;
    final err = error;
    if (err != null) throw err;
  }
}
