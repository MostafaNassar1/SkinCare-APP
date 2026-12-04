import 'package:flutter/material.dart';

import '../../core/widgets/app_logo.dart';
import '../../core/widgets/app_tab_bar.dart';
import '../../core/widgets/app_tag.dart';
import '../../core/widgets/code_input.dart';
import '../../core/widgets/icon_circle.dart';
import '../../core/widgets/level_tag.dart';
import '../../core/widgets/message_card.dart';
import '../../core/widgets/tone.dart';

/// Debug builds only: every building block of the design on one screen, to compare with the
/// approved deck (slide 5) after any change to the theme.
class DesignGalleryScreen extends StatefulWidget {
  const DesignGalleryScreen({super.key});

  @override
  State<DesignGalleryScreen> createState() => _DesignGalleryScreenState();
}

class _DesignGalleryScreenState extends State<DesignGalleryScreen> {
  bool _switch = true;
  bool _box = true;
  String _option = 'sometimes';
  final _chips = {'Fragrance (Parfum)': true, 'Parabens': false};

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 8),
      child: Text(
        t.toUpperCase(),
        style: text.labelSmall!.copyWith(color: muted),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Design gallery')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          label('Text'),
          Text('Screen title', style: text.headlineMedium),
          Text('Section title', style: text.titleLarge),
          Text('Card title', style: text.titleMedium),
          Text(
            'Body text that explains something in a calm way.',
            style: text.bodyLarge,
          ),
          Text(
            'Help text, muted',
            style: text.bodyMedium!.copyWith(color: muted),
          ),
          label('Buttons'),
          FilledButton(onPressed: () {}, child: const Text('Primary action')),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () {},
            child: const Text('Secondary action'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () {},
            child: const Text('Dangerous action'),
          ),
          const SizedBox(height: 8),
          const FilledButton(onPressed: null, child: Text('Disabled')),
          TextButton(onPressed: () {}, child: const Text('Text button')),
          label('Fields'),
          const TextField(
            decoration: InputDecoration(
              labelText: 'Email',
              helperText: 'We never share it.',
            ),
          ),
          const SizedBox(height: 12),
          const TextField(
            decoration: InputDecoration(
              labelText: 'Password',
              errorText: 'Wrong email or password.',
            ),
          ),
          const SizedBox(height: 12),
          const CodeInput(autofocus: false),
          label('Choices'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in _chips.entries)
                FilterChip(
                  label: Text(entry.key),
                  selected: entry.value,
                  onSelected: (on) => setState(() => _chips[entry.key] = on),
                ),
            ],
          ),
          RadioGroup<String>(
            groupValue: _option,
            onChanged: (value) => setState(() => _option = value!),
            child: const Column(
              children: [
                RadioListTile(value: 'often', title: Text('Often')),
                RadioListTile(value: 'sometimes', title: Text('Sometimes')),
              ],
            ),
          ),
          SwitchListTile(
            value: _switch,
            onChanged: (v) => setState(() => _switch = v),
            title: const Text('Daily skin forecast'),
          ),
          CheckboxListTile(
            value: _box,
            onChanged: (v) => setState(() => _box = v!),
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text("I don't have it yet"),
          ),
          label('Levels and tags'),
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              LevelTag('mild'),
              LevelTag('moderate'),
              LevelTag('severe'),
              LevelTag('new_level_from_server'),
              AppTag('Top pick', icon: Icons.star_rounded, tone: Tone.peach),
              AppTag('Automatic', tone: Tone.teal),
              AppTag(
                'Fewer',
                icon: Icons.trending_down_rounded,
                tone: Tone.success,
              ),
            ],
          ),
          label('Icon circles'),
          Wrap(
            spacing: 8,
            children: [
              for (final tone in Tone.values)
                IconCircle(Icons.spa_rounded, tone: tone),
            ],
          ),
          label('Messages'),
          const MessageCard(
            kind: MessageKind.info,
            message: 'For your safety, your other phones will be logged out.',
          ),
          const SizedBox(height: 8),
          const MessageCard(kind: MessageKind.success, message: 'Saved'),
          const SizedBox(height: 8),
          const MessageCard(
            kind: MessageKind.warning,
            message: 'You told us you are allergic to Fragrance (Parfum). You can still use it: it is your choice.',
          ),
          const SizedBox(height: 8),
          MessageCard(
            kind: MessageKind.alert,
            icon: Icons.medical_services_rounded,
            title: 'Please have this spot checked',
            message: 'A spot that is changing should be seen by a dermatologist soon.',
            action: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: () {},
              child: const Text('Find a clinic near me'),
            ),
          ),
          label('Card'),
          const Card(
            child: ListTile(
              leading: IconCircle(Icons.water_drop_rounded),
              title: Text('Skin profile'),
              subtitle: Text('Combination · retake the quiz'),
              trailing: Icon(Icons.chevron_right_rounded),
            ),
          ),
          label('Logo and bottom bar'),
          const Row(
            children: [
              AppLogo(size: 56),
              SizedBox(width: 16),
              AppLogo(size: 32),
            ],
          ),
          const SizedBox(height: 28),
          AppTabBar(currentIndex: 0, onTap: (_) {}),
          label('Feedback'),
          const LinearProgressIndicator(value: 0.45),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () =>
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Saved'))),
            child: const Text('Show a snack bar'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 32),
                child: Text(
                  'A bottom sheet, like the referral alert (screen 34).',
                ),
              ),
            ),
            child: const Text('Show a bottom sheet'),
          ),
        ],
      ),
    );
  }
}
