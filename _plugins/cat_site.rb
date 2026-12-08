# frozen_string_literal: true
# 우아급식: 학교급·남녀·설립 × 지역 학교 목록 페이지
require_relative 'cat_pages'

module WooaCatSite
  # key => [slug, 표시명, 학교급 정규식, 남녀(nil=전체), 설립(nil=전체)]
  KINDS = {
    'elementary' => ['elementary', '초등학교', /\A초등학교\z/, nil, nil],
    'middle' => ['middle', '중학교', /\A중학교\z/, nil, nil],
    'high' => ['high', '고등학교', /\A고등학교\z/, nil, nil],
    'special' => ['special', '특수학교', /\A특수학교\z/, nil, nil],
    'girls-middle' => ['girls-middle', '여자중학교', /\A중학교\z/, '여', nil],
    'boys-middle' => ['boys-middle', '남자중학교', /\A중학교\z/, '남', nil],
    'coed-middle' => ['coed-middle', '남녀공학 중학교', /\A중학교\z/, '남여공학', nil],
    'girls-high' => ['girls-high', '여자고등학교', /\A고등학교\z/, '여', nil],
    'boys-high' => ['boys-high', '남자고등학교', /\A고등학교\z/, '남', nil],
    'coed-high' => ['coed-high', '남녀공학 고등학교', /\A고등학교\z/, '남여공학', nil],
    'private-elementary' => ['private-elementary', '사립초등학교', /\A초등학교\z/, nil, '사립'],
    'private-middle' => ['private-middle', '사립중학교', /\A중학교\z/, nil, '사립'],
    'private-high' => ['private-high', '사립고등학교', /\A고등학교\z/, nil, '사립']
  }.freeze

  class Generator < Jekyll::Generator
    safe true
    priority :low

    def generate(site)
      files = Dir.glob(File.join(site.source, '_rawdata/schools_*.json')).sort
      rows = files.flat_map { |f| JSON.parse(File.read(f, encoding: 'utf-8')) }.reject { |s| s['slug'].to_s.empty? }
      return if rows.empty?

      items = rows.map do |s|
        cats = KINDS.filter_map do |key, (_, _, kind, coedu, found)|
          key if s['kind'].to_s =~ kind && (coedu.nil? || s['coedu'] == coedu) && (found.nil? || s['foundType'] == found)
        end
        year = s['foundYmd'].to_s[0, 4]
        coedu = { '남' => '남학교', '여' => '여학교', '남여공학' => '남녀공학' }[s['coedu']]
        extra = []
        extra << "#{year}년 개교" if year.length == 4
        extra << (s['hasMeal'] ? '급식 식단표 있음' : '')
        { name: s['schoolName'], url: "/school/#{s['slug']}/", cats: cats, sido: s['doShort'].to_s,
          city: s['sigungu'].to_s, dong: WooaCat.jibun_dong(s['addr']), addr: s['addr'], phone: s['tel'].to_s,
          sub: [s['foundType'], coedu].compact.join(' · '), extra: extra.reject(&:empty?).join(' · '),
          found: s['foundType'].to_s, year: year.to_i, meal: s['hasMeal'] ? 1 : 0 }
      end

      builder = WooaCat::Builder.new(site, items, conf)
      n = builder.build
      site.pages.each do |page|
        layout = page.data['layout']
        next unless %w[do sigungu].include?(layout) && page.data['doShort']

        page.data['catLinks'] = builder.links_for(page.data['doShort'], layout == 'do' ? nil : page.data['sigungu'])
      end
      Jekyll.logger.info 'CatGenerator:', "학교 유형×지역 페이지 #{n}개"
    end

    private

    def conf
      {
        slugs: KINDS.to_h { |c, v| [c, v[0]] },
        labels: KINDS.to_h { |c, v| [c, v[1]] },
        title_tail: '급식 식단표·연락처',
        index_title: '유형별 학교 급식 찾기',
        index_lead: '초·중·고, 여학교와 남학교, 사립학교처럼 유형을 고르면 지역 학교 목록과 급식 식단표를 볼 수 있습니다.',
        source: '나이스 교육정보 학교기본정보 기준입니다. 학교 통폐합이나 남녀공학 전환은 반영이 늦을 수 있으니 교육청 안내를 확인하세요.',
        stats: method(:stats),
        faq: [
          ['급식 식단표는 어디서 보나요?', '목록에서 학교 이름을 누르면 해당 학교의 급식 식단과 알레르기 번호를 볼 수 있습니다.'],
          ['배정받을 수 있는 학교인지 알 수 있나요?', '통학구역과 배정 방식은 이 자료에 없습니다. 관할 교육지원청에 확인하세요.']
        ]
      }
    end

    def stats(list, _kind)
      lines = []
      types = WooaHub.tally(list.map { |i| i[:found] })
      lines << "설립 유형: #{types.map { |t, n| "#{t} #{WooaHub.comma(n)}곳" }.join(', ')}" unless types.empty?
      old = list.select { |i| i[:year] > 1800 }.min_by { |i| i[:year] }
      lines << "가장 오래된 학교: #{old[:name]} (#{old[:year]}년 개교)" if old && list.size > 1
      newest = list.select { |i| i[:year] > 1800 }.max_by { |i| i[:year] }
      lines << "가장 최근에 문 연 학교: #{newest[:name]} (#{newest[:year]}년 개교)" if newest && list.size > 1
      return '' if lines.empty?

      %(<ul class="hub-facts">#{lines.map { |l| "<li>#{WooaHub.h(l)}</li>" }.join}</ul>)
    end
  end
end
