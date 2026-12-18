// Database row types (kept by hand – they mirror supabase/migrations)

export type Member = {
  id: string;
  user_id: string | null;
  full_name: string;
  language: "en" | "sv";
  hcp: number | null;
  is_admin: boolean;
  active: boolean;
};

export type Season = {
  id: string;
  year: number;
  is_current: boolean;
  annual_fee: number;
  annual_fee_due: string | null;
  round_fee: number;
  cash_deduction: number;
  late_payment_penalty: number;
  first_tee_time: string;
  tee_interval_minutes: number;
  best_scores_count: number;
};

export type GameFormat = {
  id: string;
  name_en: string;
  name_sv: string;
  rules_en: string;
  rules_sv: string;
  scoring: "individual" | "team";
  team_size: number;
  individual_scores: boolean;
  team_score_counts: boolean;
  double_points_net_birdie: boolean;
  unassisted: boolean;
};

export type Round = {
  id: string;
  season_id: string;
  play_date: string;
  kind: "competition" | "social";
  holes: 9 | 18 | null;
  title_en: string | null;
  title_sv: string | null;
  format_id: string | null;
  start_time: string | null;
  fee: number | null;
  signup_closes_at: string | null;
  cancelled: boolean;
  notes_en: string | null;
  notes_sv: string | null;
  startlist_published_at: string | null;
  results_published_at: string | null;
  game_formats?: GameFormat | null;
};

export type Signup = {
  round_id: string;
  member_id: string;
  attending: boolean;
  tee_preference: "none" | "early" | "late";
  can_sit_out?: boolean;
  sat_out?: boolean;
  cancelled_late?: boolean;
};

export type Payment = {
  id: string;
  member_id: string;
  season_id: string;
  round_id: string | null;
  kind: "annual" | "round";
  amount: number;
  marked_paid_at: string | null;
  verified_at: string | null;
};

export type ScorePart = "front9" | "back9" | "team";

export type ScoreDetail = {
  id: string;
  round_id: string;
  member_id: string;
  part: ScorePart;
  points: number;
  penalty: number;
  net_points: number;
  hcp: number | null;
  status: "submitted" | "confirmed";
  season_id: string;
  play_date: string;
  holes: number | null;
  counting: boolean;
};

export type LeaderboardRow = {
  season_id: string;
  member_id: string;
  full_name: string;
  hcp: number | null;
  total_points: number | null;
  counting_scores: number;
  confirmed_scores: number;
  rounds_played: number;
  best_score: number | null;
};
