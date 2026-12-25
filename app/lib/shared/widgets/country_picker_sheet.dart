import 'package:material_ui/material_ui.dart';
import '../../domain/models/country_catalog.dart';
import 'country_flag_widget.dart';

Future<CountryInfo?> showCountryPickerSheet(
  BuildContext context, {
  String selectedCode = 'UN',
}) {
  return showModalBottomSheet<CountryInfo>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _CountryPickerBody(selectedCode: selectedCode),
  );
}

class _CountryPickerBody extends StatefulWidget {
  final String selectedCode;
  const _CountryPickerBody({required this.selectedCode});

  @override
  State<_CountryPickerBody> createState() => _CountryPickerBodyState();
}

class _CountryPickerBodyState extends State<_CountryPickerBody> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = CountryInfo.all.where((c) {
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) || c.code.toLowerCase().contains(q);
    }).toList();

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.65,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Select Country / Region', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: false,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search country name or ISO code',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (ctx, i) {
                  final c = filtered[i];
                  final selected = c.code == widget.selectedCode.toUpperCase();
                  return ListTile(
                    leading: CountryFlagWidget(countryCode: c.code, countryName: c.name, width: 26, height: 19),
                    title: Text(c.name),
                    subtitle: Text(c.code),
                    trailing: selected ? const Icon(Icons.check_circle, color: Color(0xFF38E2BE)) : null,
                    onTap: () => Navigator.pop(ctx, c),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
