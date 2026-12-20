import 'package:dio/dio.dart';

class DownloadApi {
  static const String baseUrl = String.fromEnvironment(
    'LAQTA_API_BASE_URL',
    defaultValue: '',
  );
  static const String token = String.fromEnvironment(
    'LAQTA_API_TOKEN',
    defaultValue: '',
  );

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 45),
      sendTimeout: const Duration(seconds: 15),
      followRedirects: false,
      headers: const {'Accept': 'application/json'},
    ),
  );

  bool get isConfigured => baseUrl.trim().isNotEmpty;

  String get _root => baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');

  void _checkConfig() {
    final Uri? uri = Uri.tryParse(_root);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const DownloadApiException(
        'عنوان خادم التحميل غير صالح؛ يجب ضبط عنوان HTTPS.',
      );
    }
    if (token.trim().isEmpty) {
      throw const DownloadApiException(
        'مفتاح خادم التحميل غير مضبوط في إعدادات البناء.',
      );
    }
  }

  Options get _authOptions =>
      Options(headers: <String, String>{'Authorization': 'Bearer $token'});

  String _endpoint(String path) => '$_root/api/$path';

  Future<Map<String, dynamic>> inspect(String url) async {
    _checkConfig();
    final Response<Map<String, dynamic>> response = await _dio
        .post<Map<String, dynamic>>(
          _endpoint('inspect'),
          data: <String, dynamic>{'url': url},
          options: _authOptions,
        );
    return _map(response.data);
  }

  Future<String> createJob({
    required String url,
    required String formatId,
    required bool audioOnly,
    required bool mergeAudio,
    required String filename,
  }) async {
    _checkConfig();
    final Response<Map<String, dynamic>> response = await _dio
        .post<Map<String, dynamic>>(
          _endpoint('jobs'),
          data: <String, dynamic>{
            'url': url,
            'format_id': formatId,
            'audio_only': audioOnly,
            'merge_audio': mergeAudio,
            'filename': filename,
          },
          options: _authOptions,
        );
    final String? id = response.data?['id'] as String?;
    if (id == null || id.isEmpty) {
      throw const DownloadApiException('لم يُرجع الخادم معرّف مهمة صالحاً.');
    }
    return id;
  }

  Future<Map<String, dynamic>> getJob(String id) async {
    _checkConfig();
    final Response<Map<String, dynamic>> response = await _dio
        .get<Map<String, dynamic>>(
          _endpoint('jobs/${Uri.encodeComponent(id)}'),
          options: _authOptions,
        );
    return _map(response.data);
  }

  Future<void> downloadJob({
    required String id,
    required String savePath,
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async {
    _checkConfig();
    await _dio.download(
      _endpoint('jobs/${Uri.encodeComponent(id)}/file'),
      savePath,
      cancelToken: cancelToken,
      options: _authOptions,
      onReceiveProgress: onProgress,
    );
  }

  Future<void> deleteJob(String id) async {
    _checkConfig();
    await _dio.delete(
      _endpoint('jobs/${Uri.encodeComponent(id)}'),
      options: _authOptions,
    );
  }

  Future<void> deleteFile(String id) async {
    _checkConfig();
    await _dio.delete(
      _endpoint('files/${Uri.encodeComponent(id)}'),
      options: _authOptions,
    );
  }

  Future<List<Map<String, dynamic>>> listFiles() async {
    _checkConfig();
    final Response<List<dynamic>> response = await _dio.get<List<dynamic>>(
      _endpoint('files'),
      options: _authOptions,
    );
    return (response.data ?? <dynamic>[])
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  Map<String, dynamic> _map(Object? value) {
    if (value is Map<String, dynamic>) return value;
    throw const DownloadApiException('استجابة الخادم غير صالحة.');
  }
}

class DownloadApiException implements Exception {
  final String message;
  const DownloadApiException(this.message);

  @override
  String toString() => message;
}

final DownloadApi downloadApi = DownloadApi();
