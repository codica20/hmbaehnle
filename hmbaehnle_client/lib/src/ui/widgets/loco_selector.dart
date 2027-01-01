import 'package:material_ui/material_ui.dart';

import '../../models/client_settings.dart';
import '../../models/discovery_models.dart';
import '../../models/runtime_state.dart';
import '../../services/speed_converter.dart';

/// Displays discovered locomotives as a desktop sidebar or compact selector.
class LocoSelector extends StatelessWidget {
  const LocoSelector({
    super.key,
    required this.locomotives,
    required this.selectedAddress,
    required this.locoStateFor,
    required this.speedDisplayMode,
    required this.onSelectLoco,
    required this.isSidebar,
  });

  final List<LocomotiveConfig> locomotives;
  final int? selectedAddress;
  final LocoRuntimeState Function(int address) locoStateFor;
  final SpeedDisplayMode speedDisplayMode;
  final ValueChanged<int> onSelectLoco;
  final bool isSidebar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    if (locomotives.isEmpty) {
      return const SizedBox.shrink();
    }

    if (!isSidebar) {
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: DropdownButtonFormField<int>(
          key: const ValueKey('loco-dropdown'),
          initialValue: selectedAddress ?? locomotives.first.address,
          decoration: const InputDecoration(
            labelText: 'Lok auswählen',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.train),
          ),
          items: [
            for (final loco in locomotives)
              DropdownMenuItem<int>(
                value: loco.address,
                child: _buildCompactRow(loco),
              ),
          ],
          onChanged: (addr) {
            if (addr != null) {
              onSelectLoco(addr);
            }
          },
        ),
      );
    }

    return Container(
      width: 280,
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(color: colors.outlineVariant),
        ),
      ),
      child: Material(
        color: colors.surfaceContainerLowest,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Lokomotiven (${locomotives.length})',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(8),
              itemCount: locomotives.length,
              separatorBuilder: (context, index) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final loco = locomotives[index];
                final state = locoStateFor(loco.address);
                final selected = loco.address == selectedAddress;
                final speedLabel = SpeedConverter.formatCompact(
                  state.speedStep,
                  loco.maxStep,
                  speedDisplayMode,
                );

                return ListTile(
                  key: ValueKey('loco-tile-${loco.address}'),
                  selected: selected,
                  selectedTileColor: colors.primaryContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: CircleAvatar(
                    backgroundColor:
                        selected ? colors.primary : colors.surfaceContainerHigh,
                    foregroundColor:
                        selected ? colors.onPrimary : colors.onSurfaceVariant,
                    child: const Icon(Icons.train),
                  ),
                  title: Text(
                    loco.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('Adr. ${loco.address} · $speedLabel'),
                  trailing: _LightMiniIndicator(state: state),
                  onTap: () => onSelectLoco(loco.address),
                );
              },
            ),
          ),
        ],
        ),
      ),
    );
  }

  Widget _buildCompactRow(LocomotiveConfig loco) {
    final state = locoStateFor(loco.address);
    final speedLabel = SpeedConverter.formatCompact(
      state.speedStep,
      loco.maxStep,
      speedDisplayMode,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('${loco.name} (Adr. ${loco.address})'),
        const SizedBox(width: 8),
        Text(
          speedLabel,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(width: 8),
        _LightMiniIndicator(state: state),
      ],
    );
  }
}

class _LightMiniIndicator extends StatelessWidget {
  const _LightMiniIndicator({required this.state});

  final LocoRuntimeState state;

  @override
  Widget build(BuildContext context) {
    final isForward = state.direction == LocoDirection.forward;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          state.lightOn ? Icons.lightbulb : Icons.lightbulb_outline,
          size: 18,
          color: state.lightOn ? Colors.amber.shade700 : Colors.grey,
        ),
        const SizedBox(width: 2),
        Icon(
          isForward ? Icons.arrow_forward : Icons.arrow_back,
          size: 15,
          color: Colors.grey.shade700,
        ),
      ],
    );
  }
}
