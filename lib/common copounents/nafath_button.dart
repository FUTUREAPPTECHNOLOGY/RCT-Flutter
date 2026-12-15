import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:rct/constants/constants.dart';
import 'package:rct/generated/l10n.dart';

/// "نفاذ  تسجيل الدخول عن طريق نفاذ": the large Nafath wordmark next to the
/// full sentence, green on white with a light gray outline. Same height and
/// corner radius as [MainButton].
class NafathButton extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;

  const NafathButton({Key? key, required this.text, this.onTap})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: text,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 45.h,
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade300, width: 1),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                S.of(context).nafathBrand,
                style: TextStyle(
                  color: nafathGreenColor,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
              
                ),
              ),
              SizedBox(width: 5.w),
              Text(
                text,
                style: TextStyle(
                  color: nafathGreenColor,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              
              
            ],
          ),
        ),
      ),
    );
  }
}
