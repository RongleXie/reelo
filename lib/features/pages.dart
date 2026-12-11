import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../shared/app_shell.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return _Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ReeloWordmark(),
          const SizedBox(height: 40),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(32),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF522138), Color(0xFF211928), reeloSurface],
              ),
              border: Border.all(color: reeloAccent.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.play_circle_outline_rounded, size: 56),
                const SizedBox(height: 32),
                Text(
                  '好戏，即刻入场。',
                  style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '你的下一部心动短剧，从 Reelo 开始。',
                  style: TextStyle(fontSize: 17, height: 1.7),
                ),
                const SizedBox(height: 28),
                FilledButton.icon(
                  onPressed: () => context.go('/discover'),
                  icon: const Icon(Icons.explore_rounded),
                  label: const Text('前往发现'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          const _EmptyState(
            icon: Icons.video_library_outlined,
            title: '内容正在准备中',
            description: '当前版本尚未接入内容源，接入后将在这里展示短剧。',
          ),
        ],
      ),
    );
  }
}

class DiscoverPage extends StatelessWidget {
  const DiscoverPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const _Page(
      title: '发现',
      child: _EmptyState(
        icon: Icons.explore_outlined,
        title: '下一场好戏，即将相遇',
        description: '接入内容源后，可在这里搜索短剧、浏览分类与榜单。',
      ),
    );
  }
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  bool _history = false;

  @override
  Widget build(BuildContext context) {
    return _Page(
      title: '片库',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            children: [
              ChoiceChip(
                label: const Text('我的收藏'),
                selected: !_history,
                onSelected: (_) => setState(() => _history = false),
              ),
              ChoiceChip(
                label: const Text('观看历史'),
                selected: _history,
                onSelected: (_) => setState(() => _history = true),
              ),
            ],
          ),
          const SizedBox(height: 32),
          _EmptyState(
            icon: _history ? Icons.history_rounded : Icons.bookmark_border,
            title: _history ? '还没有观看记录' : '还没有收藏的短剧',
            description: _history ? '开始观看后，在这里继续追剧。' : '遇到喜欢的短剧后，可在这里找到收藏。',
          ),
        ],
      ),
    );
  }
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    return _Page(
      title: '我的',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 36,
            backgroundColor: reeloSurface,
            child: Icon(Icons.person_outline_rounded, size: 36),
          ),
          const SizedBox(height: 20),
          Text('欢迎来到 Reelo', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          const Text('收藏好戏，留住每一次心动。'),
          const SizedBox(height: 32),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline_rounded),
            title: const Text('关于 Reelo'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showAboutDialog(
              context: context,
              applicationName: 'Reelo',
              applicationVersion: '0.1.0',
              children: [const Text('面向手机、平板与电视的短剧应用。当前为工程初始化版本。')],
            ),
          ),
        ],
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({this.title, required this.child});

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 32),
                ],
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
      decoration: BoxDecoration(
        color: reeloSurface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          Icon(icon, size: 36, color: const Color(0xFFAD9AA7)),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Text(
            description,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFFA8A9B8), height: 1.7),
          ),
        ],
      ),
    );
  }
}
