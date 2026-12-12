import 'package:flutter/widgets.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'finance_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  runApp(const FinanceApp());
}
