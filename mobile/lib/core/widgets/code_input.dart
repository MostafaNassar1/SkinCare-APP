import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';

/// The 6 boxes for an emailed code (deck screens 3 and 6).
///
/// One real (invisible) text field sits on top of the boxes, so pasting the whole code, the
/// keyboard's code suggestion (autofill) and deleting all work as in any text field. Only digits
/// are accepted, at most [length].
class CodeInput extends StatefulWidget {
  const CodeInput({
    super.key,
    this.length = 6,
    this.onChanged,
    this.onCompleted,
    this.hasError = false,
    this.enabled = true,
    this.autofocus = true,
  });

  final int length;
  final ValueChanged<String>? onChanged;

  /// Called once each time the last digit is typed (or a full code is pasted).
  final ValueChanged<String>? onCompleted;
  final bool hasError;
  final bool enabled;
  final bool autofocus;

  @override
  State<CodeInput> createState() => _CodeInputState();
}

class _CodeInputState extends State<CodeInput> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String value) {
    setState(() {});
    widget.onChanged?.call(value);
    if (value.length == widget.length) widget.onCompleted?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    final code = _controller.text;
    final style = Theme.of(context).textTheme.titleLarge!
        .copyWith(fontSize: 22);
    return Semantics(
      label: 'Code from the email, ${widget.length} digits',
      child: Stack(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < widget.length; i++)
                _Box(
                  digit: i < code.length ? code[i] : '',
                  focused:
                      _focus.hasFocus &&
                      i == code.length.clamp(0, widget.length - 1),
                  error: widget.hasError,
                  style: style,
                ),
            ],
          ),
          Positioned.fill(
            child: Opacity(
              // the boxes show the digits; the field only receives them
              opacity: 0,
              child: TextField(
                key: const ValueKey('code-field'),
                controller: _controller,
                focusNode: _focus,
                enabled: widget.enabled,
                autofocus: widget.autofocus,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                showCursor: false,
                enableInteractiveSelection: false,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(widget.length),
                ],
                onChanged: _changed,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({
    required this.digit,
    required this.focused,
    required this.error,
    required this.style,
  });

  final String digit;
  final bool focused;
  final bool error;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final border = error
        ? AppColors.alert
        : (focused ? AppColors.teal : AppColors.line);
    return Container(
      width: 46,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border, width: 1.5),
        boxShadow: focused && !error
            ? const [BoxShadow(color: AppColors.mist, spreadRadius: 3)]
            : null,
      ),
      child: Text(digit, style: style),
    );
  }
}
