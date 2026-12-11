import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// 设置类页面中的 Miuix 文本输入行（基于 `MiuixTextField`）。
class AppTextFieldTile extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? hintText;
  final bool enabled;
  final bool obscureText;
  final Widget? suffix;

  const AppTextFieldTile({
    super.key,
    required this.label,
    required this.controller,
    this.hintText,
    required this.enabled,
    this.obscureText = false,
    this.suffix,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: MiuixTextField(
        controller: controller,
        label: hintText != null && hintText!.isNotEmpty
            ? '$label（$hintText）'
            : label,
        enabled: enabled,
        obscureText: obscureText,
        singleLine: true,
        trailingIcon: suffix,
      ),
    );
  }
}
