/// 약속 테스트 묶음. 가짜 구현과 진짜 구현이 같은 계약을 지키는지 테스트에서 확인한다.
/// 테스트 코드에서만 import 한다. `import 'package:popoling_core/testing.dart';`
library;

export 'testing/config_validator_contract.dart';
export 'testing/env_checker_contract.dart';
export 'testing/env_diff_contract.dart';
export 'testing/file_history_contract.dart';
export 'testing/github_ci_contract.dart';
export 'testing/http_probe_contract.dart';
export 'testing/item_launcher_contract.dart';
export 'testing/llm_client_contract.dart';
export 'testing/log_excerpt_contract.dart';
export 'testing/orchestrator_contract.dart';
export 'testing/port_probe_contract.dart';
export 'testing/project_repository_contract.dart';
export 'testing/project_scan_contract.dart';
export 'testing/project_secrets_contract.dart';
export 'testing/qa_runner_contract.dart';
export 'testing/runtime_query_contract.dart';
