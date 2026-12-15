import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rct/generated/l10n.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:rct/common%20copounents/custom_textformfield.dart';
import 'package:rct/common%20copounents/main_button.dart';
import 'package:rct/constants/constants.dart';
import 'package:rct/constants/linkapi.dart';
import 'package:rct/services/cache_helper.dart';
import 'package:rct/shared_pref.dart';
import 'package:rct/view-model/functions/snackbar.dart';
import 'package:rct/view/home_screen.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({Key? key}) : super(key: key);

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _nationalIdController = TextEditingController();
  final Dio _dio = Dio();
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  XFile? _image;
  bool _isLoading = false;
  bool _isNafathUser = false;
  bool _phoneWasMissingForNafath = false;

  @override
  void initState() {
    super.initState();
    Users();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _nationalIdController.dispose();
    super.dispose();
  }

  Future<void> Users() async {
    final token = await _getAuthToken();

    if (!mounted) return;
    setState(() {
      _isLoading = true;
    });

    try {
      final response = await _dio.get(
        "$linkServerName/api/user",
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            "Accept-Language": CacheHelper.getData(key: "lang"),
          },
          followRedirects: false, // Disable automatic redirects
          validateStatus: (status) {
            return status! < 500; // Accept status codes < 500
          },
        ),
      );

      if (response.statusCode == 200 && response.data is Map) {
        final responseData = Map<String, dynamic>.from(response.data as Map);
        final storedNationalId =
            await _secureStorage.read(key: 'national_id');
        final storedNafathId = await _secureStorage.read(key: 'nafath_id');
        _nameController.text = responseData["name"] ?? '';
        _emailController.text = responseData["email"] ?? '';
        _phoneController.text =
            _normalizeLocalizedDigits(responseData["phone"]?.toString() ?? '');
        final responseNationalId = responseData["national_id"]?.toString();
        _nationalIdController.text = responseNationalId != null &&
                responseNationalId.trim().isNotEmpty
            ? responseNationalId
            : storedNationalId ?? '';
        final responseNafathId = responseData["nafath_id"]?.toString();
        final nafathId = responseNafathId != null &&
                responseNafathId.trim().isNotEmpty
            ? responseNafathId
            : storedNafathId ?? '';
        if (mounted) {
          setState(() {
            _isNafathUser = nafathId.trim().isNotEmpty;
            _phoneWasMissingForNafath =
                _isNafathUser &&
                (responseData["phone"] == null ||
                    responseData["phone"].toString().trim().isEmpty);
          });
        }
      } else if (response.statusCode == 302) {
        debugPrint('Profile request redirected.');
      } else {
        debugPrint('Unexpected profile response: ${response.statusCode}');
      }
    } on DioException catch (e) {
      debugPrint('Profile request failed: ${e.response?.statusCode}');
    } catch (e) {
      debugPrint('Unexpected profile request error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<String?> _getAuthToken() async {
    return AppPreferences.getData(key: 'loginToken');
  }

  Future<void> _pickPhoto() async {
    final ImagePicker picker = ImagePicker();
    final XFile? photo = await picker.pickImage(source: ImageSource.gallery);

    if (photo != null && mounted) {
      setState(() {
        _image = photo;
      });
    }
  }

  Future<void> _updateProfile(Map<String, dynamic> data) async {
    final local = S.of(context);
    final token = await _getAuthToken();
    if (token == null) {
      showSnackBar(context, local.errorPleaseTryAgain, Colors.red);
      return;
    }

    if (!mounted) return;
    setState(() {
      _isLoading = true;
    });
    try {
      final response = await _dio.post(
        '$linkServerName/api/users/update',
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
        ),
        data: FormData.fromMap(data),
      );

      if (response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300) {
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const HomeScreen()),
          );
        }
      } else {
        final message = response.statusCode == 422
            ? _validationErrorMessage(response.data)
            : null;
        if (mounted) {
          showSnackBar(
            context,
            message ?? local.errorPleaseTryAgain,
            Colors.red,
          );
        }
      }
    } on DioException catch (e) {
      final message = e.response?.statusCode == 422
          ? _validationErrorMessage(e.response?.data)
          : null;
      if (mounted) {
        showSnackBar(
          context,
          message ?? local.errorPleaseTryAgain,
          Colors.red,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  String? _validationErrorMessage(dynamic responseData) {
    if (responseData is! Map || responseData['errors'] is! Map) return null;

    final messages = <String>[];
    for (final error in (responseData['errors'] as Map).values) {
      if (error is String && error.isNotEmpty) {
        messages.add(error);
      } else if (error is Iterable) {
        messages.addAll(
          error.whereType<String>().where((message) => message.isNotEmpty),
        );
      }
    }
    return messages.isEmpty ? null : messages.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final local = S.of(context);

    return Scaffold(
        backgroundColor: Colors.white,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          centerTitle: true,
          backgroundColor: Colors.transparent,
          leading: IconButton(
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.arrow_back_ios, color: whiteBackGround),
          ),
          title: Text(
            local.profile,
            style: const TextStyle(
                color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
          ),
        ),
        body: Column(
          children: [
            // Stack with a fixed height
            SizedBox(
              height: 250, // Adjust height
              child: Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 250,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.only(
                          bottomRight: Radius.circular(30),
                          bottomLeft: Radius.circular(30),
                        ),
                        color: primaryColor,
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: Center(
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 50.0),
                              child: Image.asset(
                                "assets/images/h512-removebg-preview.png",
                                height: 150,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Expanded for content
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: ListView(
                  padding: EdgeInsets.zero, // Remove default ListView padding
                  children: [
                    SizedBox(height: 20), // Reduce space
                    ..._buildProfileFields(local),
                    SizedBox(height: 10), // Adjust spacing
                    _buildImageSelectionButton(local),
                    SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 50.0),
                      child: MainButton(
                        text: _isLoading ? local.saving : local.save,
                        backGroundColor: primaryColor,
                        onTap: _isLoading
                            ? null
                            : () async {
                                final phone = _phoneController.text;
                                final phoneCanBeEmpty =
                                    _phoneWasMissingForNafath && phone.isEmpty;
                                if (!phoneCanBeEmpty &&
                                    !RegExp(r'^05[0-9]{8}$').hasMatch(phone)) {
                                  showSnackBar(
                                      context,
                                      local.pleaseenteravalidphonenumber,
                                      redColor);
                                  return;
                                }
                                final Map<String, dynamic> data = {
                                  'name': _nameController.text,
                                  'email': _emailController.text,
                                  'phone': phone,
                                  'national_id': _nationalIdController.text,
                                };
                                if (_image != null) {
                                  data['image'] = await MultipartFile.fromFile(
                                    _image!.path,
                                  );
                                }
                                await _updateProfile(data);
                              },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ));
  }

  List<Widget> _buildProfileFields(local) {
    return [
      _buildTextField(local.name, _nameController),
      SizedBox(height: 10.h),
      _buildTextField(local.email, _emailController),
      SizedBox(height: 10.h),
      _buildTextField(
        local.nationalID,
        _nationalIdController,
        enabled: !_isNafathUser,
      ),
      SizedBox(height: 10.h),
      _buildTextField(local.phone, _phoneController,
          numberofdigits: 10,
          digitsOnly: true,
          onChanged: (value) {
            if (_phoneWasMissingForNafath) setState(() {});
          }),
      if (_phoneWasMissingForNafath && _phoneController.text.isEmpty) ...[
        SizedBox(height: 6.h),
        Text(
          CacheHelper.getData(key: 'lang') == 'en'
              ? 'Add your mobile number to use it for future logins.'
              : 'أضف رقم جوالك لتسجيل الدخول به لاحقاً',
          style: TextStyle(fontSize: 12, color: Colors.grey[700]),
        ),
      ],
    ];
  }

  Widget _buildTextField(String label, TextEditingController controller,
      {int? numberofdigits,
      bool digitsOnly = false,
      bool enabled = true,
      ValueChanged<String>? onChanged}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        SizedBox(height: 10.h),
        TextFormFieldCustom(
          numberofdigits: numberofdigits,
          inputFormatters: digitsOnly
              ? [
                  TextInputFormatter.withFunction((oldValue, newValue) {
                    final text = _normalizeLocalizedDigits(newValue.text);
                    if (!RegExp(r'^[0-9]*$').hasMatch(text)) return oldValue;
                    return newValue.copyWith(text: text);
                  }),
                ]
              : null,
          inputType: digitsOnly ? TextInputType.phone : null,
          context: context,
          labelText: controller.text.isNotEmpty ? controller.text : label,
          controller: controller,
          enabled: enabled,
          onChanged: onChanged ?? (value) {},
        ),
      ],
    );
  }

  String _normalizeLocalizedDigits(String value) {
    return value.replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (match) {
      final code = match.group(0)!.codeUnitAt(0);
      final zero = code >= 0x06f0 ? 0x06f0 : 0x0660;
      return String.fromCharCode(0x30 + code - zero);
    });
  }

  Widget _buildImageSelectionButton(local) {
    return InkWell(
      onTap: _pickPhoto,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: primaryColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(
          child: Text(
            local.chooseImage,
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );
  }
}
