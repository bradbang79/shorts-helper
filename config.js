// Supabase 연결 정보
// Supabase 대시보드 → Project Settings → API 에서 복사해 넣으세요.
//  - Project URL       → SUPABASE_URL
//  - anon public key   → SUPABASE_ANON_KEY   (공개용 키라서 여기 적어도 안전합니다.
//                                             service_role 키는 절대 넣지 마세요!)
window.SHORTS_CONFIG = {
  SUPABASE_URL: "https://xkkpurtkfgxjuslvatoh.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_CCs9UmDwjX8OTvl8uVrm-Q_vEsMgq6D",

  // 비공개 보관함 이름과 그 안의 설치 파일 이름 (setup.sql 과 맞춰 둠)
  BUCKET: "releases",
  FILE_NAME: "shorts_agent.zip",

  // 문의 연락처 (승인 대기 화면에 보임). 비워 두면 표시하지 않습니다.
  CONTACT: "",
};
