# frozen_string_literal: true
# 학교 이름 표기 헬퍼 (2026-12-20)
# 사람들은 "개웅중학교"보다 "개웅중 급식"처럼 줄여서 검색하므로, 제목·본문에 정식 이름과 줄임 이름을 함께 쓴다.
#   개웅중학교     -> 개웅중학교(개웅중)
#   숙명여자고등학교 -> 숙명여자고등학교(숙명여고)
# 부설·방송통신 과정 등 줄임말이 모호한 이름은 그대로 둔다.
module WooaSchoolLabel
  module_function

  def short(name)
    n = name.to_s.strip
    return nil if n.empty? || n.include?('부설') || n.include?('방송통신') || n.include?('(')
    m = n.match(/\A(.+?)(여자|남자)?(초등학교|중학교|고등학교)\z/)
    return nil unless m
    base, gender, kind = m[1], m[2], m[3]
    kind_short = { '초등학교' => '초', '중학교' => '중', '고등학교' => '고' }[kind]
    gender_short = gender ? { '여자' => '여', '남자' => '남' }[gender] : nil
    s = gender_short && kind_short != '초' ? "#{base}#{gender_short}#{kind_short}" : "#{base}#{gender}#{kind_short}"
    s == n ? nil : s
  end

  def label(name)
    s = short(name)
    s ? "#{name}(#{s})" : name.to_s
  end
end
