# frozen_string_literal: true
# 분류 × 지역(전국→시도→시군구→동) 목록 페이지 공통 생성기 (2026-12-08)
# 사이트별 설정은 cat_site.rb 에 있다.
require_relative 'hub_common'

module WooaCat
  MIN = 3

  # 상세주소의 "(○○동, 건물명)" 에서 동/읍/면 이름을 되살린다
  DONG_RX = /\(([가-힣]+[0-9]*(?:동|읍|면|가))\s*[,_)]/.freeze
  DONG_BAD = /상가\z|관리동|아파트|별관|본관|신관|단지|타워|센터|학원|\A(가|나|라|마|바|아|에이|비)동\z/.freeze

  def self.recover_dong(*texts)
    texts.each do |t|
      m = DONG_RX.match(t.to_s)
      return m[1] if m && m[1] !~ DONG_BAD
    end
    nil
  end

  JIBUN_RX = /(?:시|군|구)\s+([가-힣]+[0-9]*(?:동|읍|면|가))(?=\s|\d|\z)/.freeze

  # 지번주소("○○시 △△동 12-3")에서 동/읍/면, 없으면 괄호 안 동 이름
  def self.jibun_dong(*addrs)
    addrs.each do |t|
      m = JIBUN_RX.match(t.to_s)
      return m[1].sub(GU_PREFIX, '') if m && m[1] !~ DONG_BAD
    end
    recover_dong(*addrs).to_s
  end

  # 원본 주소에서 구와 동이 붙어 있는 경우("마산합포구교방동")의 구 이름
  GU_PREFIX = /\A(?:마산합포|마산회원|의창|성산|진해|장안|권선|팔달|영통|수정|중원|분당|덕양|일산동|일산서|만안|동안|상록|단원|처인|기흥|수지|상당|서원|흥덕|청원|동남|서북|완산|덕진|원미|소사|오정)구(?=[가-힣])/.freeze

  # 원본(_raw.json)의 좌표 → 지번주소
  def self.lot_index(source, file)
    path = File.join(source, file)
    return {} unless File.exist?(path)

    JSON.parse(File.read(path, encoding: 'utf-8')).each_with_object({}) do |r, h|
      h[[r['LATITUDE'].to_s, r['LONGITUDE'].to_s]] = r['LNMADR'].to_s
    end
  end

  # items: {name, cats:[분류], sido, city, dong, addr, phone, sub, extra}
  # conf : noun, slugs{분류=>slug}, labels{분류=>표시명}, stats(list,cat)->html,
  #        index_title, index_lead, cat_title(분류, 장소, 건수), source, cap
  class Builder
    def initialize(site, items, conf)
      @site = site
      @conf = conf
      @items = items.reject { |i| i[:city].to_s.empty? || i[:sido].to_s.empty? }
      @tree = {} # 분류 => 시도 => 시군구 => [items]
      @items.each do |i|
        i[:cats].each do |c|
          (((@tree[c] ||= {})[i[:sido]] ||= {})[i[:city]] ||= []) << i
        end
      end
      @made = 0
    end

    attr_reader :tree

    def build
      cats = @conf[:slugs].keys.select { |c| @tree[c] }
      cats.each { |c| cat_pages(c) }
      index_page(cats)
      extend_static_sitemap
      @made
    end

    # 기존 지역 페이지(시도·시군구·동)에 넣을 분류 링크
    def links_for(sido, city = nil, dong = nil)
      @conf[:slugs].keys.filter_map do |c|
        by_sido = @tree.dig(c, sido)
        next unless by_sido
        next if dong && !real_dong?(dong)

        n, url =
          if city.nil?
            [by_sido.values.sum(&:size), url_for(c, sido)]
          elsif dong.nil?
            [by_sido[city]&.size.to_i, url_for(c, sido, city)]
          else
            [by_sido[city]&.count { |i| i[:dong] == dong }.to_i, url_for(c, sido, city, dong)]
          end
        { 'name' => label(c), 'count' => n, 'url' => url } if n >= MIN
      end.sort_by { |l| -l['count'] }.first(@conf[:chip_cap] || 60)
    end

    def url_for(cat, sido = nil, city = nil, dong = nil)
      parts = ['cat', @conf[:slugs][cat], sido, city && WooaHub.slugify(city), dong && WooaHub.slugify(dong)].compact
      "/#{parts.join('/')}/"
    end

    private

    # 사이트에 직접 만든 sitemap.xml 이 있으면 jekyll-sitemap 이 돌지 않으므로 새 주소를 덧붙인다
    def extend_static_sitemap
      static = @site.static_files.find { |f| f.relative_path == '/sitemap.xml' }
      return unless static

      base = @site.config['url'].to_s
      today = Time.now.strftime('%Y-%m-%d')
      entries = @site.pages.select { |pg| pg.url.start_with?('/cat/') }.map do |pg|
        path = pg.url.split('/', -1).map { |part| CGI.escapeURIComponent(part) }.join('/')
        "  <url><loc>#{base}#{path}</loc><lastmod>#{today}</lastmod></url>
"
      end.join
      xml = File.read(static.path, encoding: 'utf-8').sub('</urlset>') { "#{entries}</urlset>" }
      @site.static_files.delete(static)
      page = Jekyll::PageWithoutAFile.new(@site, @site.source, '', 'sitemap.xml')
      page.content = xml
      page.data = { 'layout' => nil, 'sitemap' => false }
      @site.pages << page
    end

    def label(cat)
      @conf[:labels][cat] || cat
    end

    def real_dong?(d)
      !d.to_s.empty? && !d.to_s.start_with?('기타')
    end

    def add(url, title, desc, body)
      body << %(<p class="hub-note">#{WooaHub.h(@conf[:source])}</p>)
      @site.pages << WooaHub::Page.new(@site, url[1..-2], title, desc[0, 155], body)
      @made += 1
    end

    def crumb(*parts)
      s = +%(<nav class="breadcrumb"><a href="/">홈</a>)
      parts.each do |text, url|
        s << '<span>›</span>'
        s << (url ? %(<a href="#{WooaHub.h(url)}">#{WooaHub.h(text)}</a>) : %(<span>#{WooaHub.h(text)}</span>))
      end
      s << '</nav>'
    end

    def head(title, sub, lead)
      %(<div class="hub-header"><h1>#{WooaHub.h(title)}</h1><p>#{WooaHub.h(sub)}</p></div>) +
        %(<p class="hub-lead">#{WooaHub.h(lead)}</p>)
    end

    def section(title, inner)
      %(<div class="hub-section"><h2>#{WooaHub.h(title)}</h2>#{inner}</div>)
    end

    def top_text(pairs, n = 3)
      pairs.sort_by { |k, v| [-v, k.to_s] }.first(n).map { |k, v| "#{k} #{WooaHub.comma(v)}곳" }.join(', ')
    end

    def card(item, with_dong: false)
      tag = item[:url] ? 'a' : 'div'
      href = item[:url] ? %( href="#{WooaHub.h(item[:url])}") : ''
      s = +%(<#{tag}#{href} class="hub-card"><span class="hub-card-name">#{WooaHub.h(item[:name])}</span>)
      sub = [with_dong && real_dong?(item[:dong]) ? item[:dong] : nil, item[:sub]].compact.reject(&:empty?)
      s << %(<span class="hub-card-sub">#{WooaHub.h(sub.join(' · '))}</span>) unless sub.empty?
      s << %(<span class="hub-card-addr">📍 #{WooaHub.h(item[:addr])}</span>) unless item[:addr].to_s.empty?
      s << %(<span class="hub-card-addr">📞 #{WooaHub.h(item[:phone])}</span>) unless item[:phone].to_s.empty?
      s << %(<span class="hub-card-extra">#{WooaHub.h(item[:extra])}</span>) unless item[:extra].to_s.empty?
      s << "</#{tag}>"
    end

    def cards(list, with_dong: false)
      cap = @conf[:cap] || 60
      shown = list.sort_by { |i| i[:name].to_s }.first(cap)
      s = +'<div class="hub-section"><div class="hub-grid">'
      shown.each_with_index do |i, n|
        s << %(</div>#{WooaHub::AD}<div class="hub-grid">) if n == 30
        s << card(i, with_dong: with_dong)
      end
      s << '</div>'
      s << %(<p class="hub-note">전체 #{WooaHub.comma(list.size)}곳 중 #{shown.size}곳을 이름순으로 보여줍니다.#{list.any? { |i| real_dong?(i[:dong]) } ? ' 나머지는 동네별 페이지에서 확인하세요.' : ''}</p>) if list.size > shown.size
      s << '</div>'
    end

    def faq(cat, place, list, area_pairs)
      name = label(cat)
      first = "#{place} #{WooaHub.josa(name, '은', '는')} 몇 곳인가요?"
      pairs = [[first, "공공데이터 기준 #{WooaHub.comma(list.size)}곳입니다."]]
      pairs << ["#{place}에서 #{WooaHub.josa(name, '이', '가')} 많은 곳은 어디인가요?", "#{top_text(area_pairs)} 순입니다."] if area_pairs.size > 1
      pairs.concat(@conf[:faq])
      WooaHub.faq(pairs)
    end

    def cat_pages(cat)
      name = label(cat)
      sidos = @tree[cat].to_h { |s, cities| [s, cities.values.flatten(1)] }
      all = sidos.values.flatten(1)
      sido_counts = sidos.map { |s, l| [s, l.size] }

      body = +crumb(['분류별', '/cat/'], [name, nil])
      body << head("전국 #{name}", "총 #{WooaHub.comma(all.size)}곳",
                   "전국에 등록된 #{WooaHub.josa(name, '은', '는')} #{WooaHub.comma(all.size)}곳입니다. #{top_text(sido_counts)} 순으로 많습니다.")
      body << WooaHub::AD
      body << section('시도별', WooaHub.chips(sido_counts.sort_by { |_, n| -n }.map { |s, n| [s, n, n >= MIN ? url_for(cat, s) : nil] }))
      body << @conf[:stats].call(all, cat)
      body << cards(all) if @conf[:list_all]
      body << faq(cat, '전국', all, sido_counts)
      add(url_for(cat), "전국 #{name} #{WooaHub.comma(all.size)}곳 - 지역별 찾기", "전국 #{name} #{WooaHub.comma(all.size)}곳을 시도·시군구·동별로 확인하세요.", body)

      sidos.each do |sido, list|
        next if list.size < MIN

        sido_page(cat, sido, list)
      end
    end

    def sido_page(cat, sido, list)
      name = label(cat)
      cities = @tree[cat][sido]
      counts = cities.map { |c, l| [c, l.size] }
      body = +crumb(['분류별', '/cat/'], [name, url_for(cat)], [sido, nil])
      body << head("#{sido} #{name}", "총 #{WooaHub.comma(list.size)}곳",
                   "#{sido}에 등록된 #{WooaHub.josa(name, '은', '는')} #{WooaHub.comma(list.size)}곳입니다. #{top_text(counts)} 순으로 많습니다.")
      body << WooaHub::AD
      body << section('시군구별', WooaHub.chips(counts.sort.map { |c, n| [c, n, n >= MIN ? url_for(cat, sido, c) : nil] }))
      body << @conf[:stats].call(list, cat)
      few = counts.select { |_, n| n < MIN }.flat_map { |c, _| cities[c] }
      if @conf[:list_all]
        body << cards(list)
      elsif !few.empty?
        body << cards(few)
      end
      body << faq(cat, sido, list, counts)
      add(url_for(cat, sido), "#{sido} #{name} #{WooaHub.comma(list.size)}곳 - 시군구별 목록", "#{sido} #{name} #{WooaHub.comma(list.size)}곳. #{top_text(counts)}.", body)

      cities.each do |city, sub|
        city_page(cat, sido, city, sub) if sub.size >= MIN
      end
    end

    def city_page(cat, sido, city, list)
      name = label(cat)
      dongs = list.select { |i| real_dong?(i[:dong]) }.group_by { |i| i[:dong] }
      counts = dongs.map { |d, l| [d, l.size] }
      names = list.map { |i| i[:name] }.sort.first(3).join(', ')
      lead = "#{sido} #{city}에 등록된 #{WooaHub.josa(name, '은', '는')} #{WooaHub.comma(list.size)}곳입니다. "
      lead += counts.empty? ? "#{names} 등이 있습니다." : "동네별로는 #{top_text(counts)} 순입니다."

      body = +crumb(['분류별', '/cat/'], [name, url_for(cat)], [sido, url_for(cat, sido)], [city, nil])
      body << head("#{city} #{name}", "#{sido} · 총 #{WooaHub.comma(list.size)}곳", lead)
      body << WooaHub::AD
      unless counts.empty?
        body << section("#{city} 동네별", WooaHub.chips(counts.sort_by { |d, n| [-n, d] }.map { |d, n| [d, n, n >= MIN ? url_for(cat, sido, city, d) : nil] }))
      end
      body << @conf[:stats].call(list, cat)
      body << cards(list, with_dong: true)
      others = @tree[cat][sido].filter_map { |c, l| [c, l.size, url_for(cat, sido, c)] if c != city && l.size >= MIN }
      body << section("#{sido} 다른 시군구 #{name}", WooaHub.chips(others.sort_by { |_, n, _| -n })) unless others.empty?
      body << section("#{city}의 다른 분류", WooaHub.chips(siblings(cat, sido, city))) unless siblings(cat, sido, city).empty?
      body << faq(cat, city, list, counts)
      add(url_for(cat, sido, city), "#{city} #{name} #{WooaHub.comma(list.size)}곳 - #{sido} #{@conf[:title_tail]}",
          "#{sido} #{city} #{name} #{WooaHub.comma(list.size)}곳의 주소와 연락처. #{names}.", body)

      dongs.each do |dong, sub|
        dong_page(cat, sido, city, dong, sub, counts) if sub.size >= MIN
      end
    end

    def dong_page(cat, sido, city, dong, list, counts)
      name = label(cat)
      names = list.map { |i| i[:name] }.sort.first(3).join(', ')
      body = +crumb(['분류별', '/cat/'], [name, url_for(cat)], [sido, url_for(cat, sido)], [city, url_for(cat, sido, city)], [dong, nil])
      body << head("#{dong} #{name}", "#{sido} #{city} · 총 #{WooaHub.comma(list.size)}곳",
                   "#{sido} #{city} #{dong}에서 확인되는 #{name}: #{WooaHub.comma(list.size)}곳. #{names} 등이 있습니다.")
      body << WooaHub::AD
      body << @conf[:stats].call(list, cat)
      body << cards(list)
      others = counts.filter_map { |d, n| [d, n, url_for(cat, sido, city, d)] if d != dong && n >= MIN }
      body << section("#{city} 다른 동네 #{name}", WooaHub.chips(others.sort_by { |_, n, _| -n })) unless others.empty?
      here = siblings(cat, sido, city, dong)
      body << section("#{dong}의 다른 분류", WooaHub.chips(here)) unless here.empty?
      body << faq(cat, "#{city} #{dong}", list, [])
      add(url_for(cat, sido, city, dong), "#{dong} #{name} #{list.size}곳 - #{sido} #{city} #{@conf[:title_tail]}",
          "#{sido} #{city} #{dong} #{name} #{list.size}곳. #{names}.", body)
    end

    def siblings(cat, sido, city, dong = nil)
      @conf[:slugs].keys.filter_map do |other|
        next if other == cat

        l = @tree.dig(other, sido, city)
        next unless l

        n = dong ? l.count { |i| i[:dong] == dong } : l.size
        [label(other), n, url_for(other, sido, city, dong)] if n >= MIN
      end.sort_by { |_, n, _| -n }.first(@conf[:chip_cap] || 60)
    end

    def index_page(cats)
      body = +crumb(['분류별', nil])
      body << head(@conf[:index_title], "#{cats.size}개 분류", @conf[:index_lead])
      body << WooaHub::AD
      counts = cats.map { |c| [label(c), @tree[c].values.sum { |h| h.values.sum(&:size) }, url_for(c)] }
      body << WooaHub.chips(counts.sort_by { |_, n, _| -n })
      add('/cat/', @conf[:index_title], @conf[:index_lead], body)
    end
  end
end
