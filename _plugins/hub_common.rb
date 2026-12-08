# frozen_string_literal: true
# 시군구 · 시군구×종류 목록 페이지 공통 생성기 (2026-12-08)
# 사이트별 설정은 hub_site.rb 의 WooaHubSite 에 있다.
require 'cgi'
require 'json'

module WooaHub
  module_function

  def h(s)
    CGI.escapeHTML(s.to_s).gsub('{', '&#123;').gsub('}', '&#125;')
  end

  def slugify(s)
    s.to_s.strip.gsub(/[^가-힣A-Za-z0-9]+/, '-').gsub(/\A-+|-+\z/, '')
  end

  # 받침에 따라 조사 붙이기: josa('낚시터', '은', '는') => '낚시터는'
  def josa(word, with, without)
    last = word.to_s.gsub(/[^가-힣]/, '')[-1]
    batchim = last && ((last.ord - 0xAC00) % 28) != 0
    "#{word}#{batchim ? with : without}"
  end

  # 시도 페이지(data[key] == 시도명)에 시군구 링크 목록 넣기 (_includes/hub_cities.html)
  def link_regions(site, items, builder, key)
    site.pages.each do |page|
      sido = page.data[key]
      next unless sido && page.data['layout'] == 'region' && sido != '세종'

      list = items.select { |i| i[:sido] == sido && valid_city?(i[:city]) }
      next if list.empty?

      slug = list.first[:sido_slug]
      page.data['cities'] = list.map { |i| i[:city] }.tally.sort.map do |city, count|
        { 'name' => city, 'count' => count, 'url' => builder.city_url(slug, city) }
      end
    end
  end

  def valid_city?(c)
    !(c.to_s =~ /\A[가-힣 ]+(시|군|구)\z/).nil?
  end

  def km(a, b)
    rad = Math::PI / 180
    x = (b[1] - a[1]) * rad * Math.cos((a[0] + b[0]) / 2 * rad)
    y = (b[0] - a[0]) * rad
    Math.sqrt(x * x + y * y) * 6371
  end

  def point(item)
    lat = item[:lat].to_f
    lng = item[:lng].to_f
    return nil unless lat > 32 && lat < 40 && lng > 123 && lng < 133

    [lat, lng]
  end

  def comma(n)
    n.to_s.reverse.scan(/\d{1,3}/).join(',').reverse
  end

  # [[이름, 개수], ...] 많은 순
  def tally(values)
    values.reject { |v| v.to_s.empty? }.tally.sort_by { |k, v| [-v, k.to_s] }
  end

  def card(item, with_city: false)
    sub = []
    sub << h(item[:city]) if with_city
    sub << h(item[:cat])
    s = +%(<a href="#{h(item[:url])}" class="hub-card"><span class="hub-card-name">#{h(item[:name])}</span>)
    s << %(<span class="hub-card-sub">#{sub.join(' · ')}</span>)
    s << %(<span class="hub-card-addr">📍 #{h(item[:addr])}</span>) unless item[:addr].to_s.empty?
    s << %(<span class="hub-card-addr">📞 #{h(item[:phone])}</span>) unless item[:phone].to_s.empty?
    s << %(<span class="hub-card-extra">#{h(item[:extra])}</span>) unless item[:extra].to_s.empty?
    s << '</a>'
  end

  def chips(list)
    out = +'<div class="hub-chips">'
    list.each do |label, count, url|
      inner = %(#{h(label)} <b>#{count}</b>)
      out << (url ? %(<a href="#{h(url)}" class="hub-chip">#{inner}</a>) : %(<span class="hub-chip is-plain">#{inner}</span>))
    end
    out << '</div>'
  end

  def faq(pairs)
    return '' if pairs.empty?

    out = +'<div class="hub-section"><h2>자주 묻는 질문</h2>'
    pairs.each { |q, a| out << %(<details class="hub-faq"><summary>#{h(q)}</summary><p>#{h(a)}</p></details>) }
    out << '</div>'
    ld = {
      '@context' => 'https://schema.org', '@type' => 'FAQPage',
      'mainEntity' => pairs.map { |q, a| { '@type' => 'Question', 'name' => q, 'acceptedAnswer' => { '@type' => 'Answer', 'text' => a } } }
    }
    out << %(<script type="application/ld+json">#{JSON.generate(ld).gsub('</', '<\/').gsub('{{', '{ {').gsub('{%', '{ %')}</script>)
  end

  AD = %(<div class="ad-slot">{% include ad.html %}</div>)

  class Page < Jekyll::PageWithoutAFile
    def initialize(site, dir, title, description, body)
      super(site, site.source, dir, 'index.html')
      self.content = body
      self.data = { 'layout' => 'hub', 'title' => title, 'description' => description }
    end
  end

  # items: {name,url,sido,sido_slug,city,cat,cat_slug,addr,phone,lat,lng,extra,raw}
  class Builder
    MIN_COMBO = 3

    def initialize(site, items, conf)
      @site = site
      @conf = conf
      @all = items
      @items = items.select { |i| i[:sido] != '세종' && WooaHub.valid_city?(i[:city]) }
      @by_cat = items.group_by { |i| i[:cat] }
    end

    def build
      hubs = {}
      @items.each do |i|
        keys = [i[:city]]
        keys << i[:city].split.first if i[:city].include?(' ') # 구가 있는 시는 시 전체 페이지도
        keys.uniq.each { |c| (hubs[[i[:sido], c]] ||= []) << i }
      end
      @hubs = hubs
      @cities_by_sido = hubs.keys.group_by(&:first)
      pages = 0
      hubs.each do |(sido, city), list|
        sigungu_page(sido, city, list)
        pages += 1
        next if @conf[:no_combo]

        list.group_by { |i| i[:cat] }.each do |cat, sub|
          next if sub.size < MIN_COMBO

          combo_page(sido, city, cat, sub)
          pages += 1
        end
      end
      pages
    end

    def city_url(sido_slug, city)
      "/region/#{sido_slug}/#{WooaHub.slugify(city)}/"
    end

    def combo_url(sido_slug, city, cat_slug)
      "#{city_url(sido_slug, city)}#{cat_slug}/"
    end

    private

    def noun
      @conf[:noun]
    end

    def sigungu_page(sido, city, list)
      sido_slug = list.first[:sido_slug]
      cats = WooaHub.tally(list.map { |i| i[:cat] })
      with_phone = list.count { |i| !i[:phone].to_s.empty? }
      top = cats.first(3).map { |c, n| "#{c} #{n}곳" }.join(', ')
      single = @conf[:no_combo]
      sample = list.first(3).map { |i| i[:name] }.join(', ')
      lead = "#{sido} #{city}에 등록된 #{WooaHub.josa(noun, '은', '는')} 모두 #{list.size}곳입니다. "
      lead += single ? "#{sample} 등이 있습니다." : "많은 순서는 #{top}입니다."
      lead += " 전화번호가 공개된 곳은 #{with_phone}곳입니다." if with_phone.positive?

      body = +breadcrumb(sido, sido_slug, [city, nil])
      body << header("#{city} #{noun}", "#{sido} · 총 #{list.size}곳")
      body << %(<p class="hub-lead">#{WooaHub.h(lead)}</p>)
      body << WooaHub::AD
      unless single
        body << %(<div class="hub-section"><h2>#{WooaHub.h(city)} #{@conf[:cat_label]}별</h2>)
        body << WooaHub.chips(cats.map do |c, n|
          slug = list.find { |i| i[:cat] == c }[:cat_slug]
          [c, n, n >= MIN_COMBO ? combo_url(sido_slug, city, slug) : nil]
        end)
        body << '</div>'
      end
      body << @conf[:stats].call(list)

      shown = 0
      cats.each do |c, n|
        group = list.select { |i| i[:cat] == c }.sort_by { |i| i[:name].to_s }
        body << %(<div class="hub-section"><h2>#{WooaHub.h(c)} #{n}곳</h2><div class="hub-grid">)
        group.each { |i| body << WooaHub.card(i) }
        body << '</div></div>'
        before = shown
        shown += n
        body << WooaHub::AD if before / 40 != shown / 40
      end

      if single
        near = nearby(cats.first.first, sido, city, list)
        unless near.empty?
          body << %(<div class="hub-section"><h2>#{WooaHub.h(city)}에서 가까운 다른 지역 #{WooaHub.h(noun)}</h2><div class="hub-grid">)
          near.each do |d, i|
            body << WooaHub.card(i.merge(extra: "#{city} 중심에서 직선 약 #{d < 10 ? d.round(1) : d.round}km"), with_city: true)
          end
          body << '</div></div>'
        end
      end

      body << other_cities(sido, sido_slug, city)
      body << WooaHub.faq(@conf[:sigungu_faq].call(sido, city, list, cats))
      body << source_note

      dir = city_url(sido_slug, city)[1..-2]
      title = "#{city} #{noun} #{list.size}곳 - #{sido} #{single ? sample : cats.first(3).map(&:first).join('·')}"
      desc = "#{sido} #{city} #{noun} #{list.size}곳의 주소와 연락처. #{single ? sample : top}."[0, 155]
      @site.pages << Page.new(@site, dir, title, desc, body)
    end

    def combo_page(sido, city, cat, list)
      sido_slug = list.first[:sido_slug]
      cat_slug = list.first[:cat_slug]
      list = list.sort_by { |i| i[:name].to_s }
      with_phone = list.count { |i| !i[:phone].to_s.empty? }
      names = list.first(3).map { |i| i[:name] }.join(', ')
      label = @conf[:combo_label] ? @conf[:combo_label].call(cat) : cat
      lead ="#{sido} #{city}에서 확인되는 #{label}: #{list.size}곳. #{names} 등이 있습니다."
      lead += " 전화번호가 공개된 곳은 #{with_phone}곳입니다." if with_phone.positive?

      body = +breadcrumb(sido, sido_slug, [city, city_url(sido_slug, city)], [cat, nil])
      body << header("#{city} #{label}", "#{sido} · 총 #{list.size}곳")
      body << %(<p class="hub-lead">#{WooaHub.h(lead)}</p>)
      body << WooaHub::AD
      body << @conf[:stats].call(list)
      body << '<div class="hub-section"><div class="hub-grid">'
      list.each { |i| body << WooaHub.card(i) }
      body << '</div></div>'

      near = nearby(cat, sido, city, list)
      unless near.empty?
        body << %(<div class="hub-section"><h2>#{WooaHub.h(city)}에서 가까운 다른 지역 #{WooaHub.h(label)}</h2><div class="hub-grid">)
        near.each do |d, i|
          item = i.merge(extra: "#{city} 중심에서 직선 약 #{d < 10 ? d.round(1) : d.round}km")
          body << WooaHub.card(item, with_city: true)
        end
        body << '</div></div>'
      end

      links = (@cities_by_sido[sido] || []).filter_map do |_, other|
        next if other == city

        n = @hubs[[sido, other]].count { |i| i[:cat] == cat }
        [other, n, combo_url(sido_slug, other, cat_slug)] if n >= MIN_COMBO
      end
      unless links.empty?
        body << %(<div class="hub-section"><h2>#{WooaHub.h(sido)} 다른 시군구 #{WooaHub.h(label)}</h2>)
        body << WooaHub.chips(links.sort_by { |_, n, _| -n })
        body << '</div>'
      end
      body << WooaHub.faq(@conf[:combo_faq].call(sido, city, cat, list, near))
      body << source_note

      dir = combo_url(sido_slug, city, cat_slug)[1..-2]
      title = "#{city} #{label} #{list.size}곳 - 위치·연락처 (#{sido})"
      desc = "#{sido} #{city} #{label} #{list.size}곳의 주소와 연락처. #{names}."[0, 155]
      @site.pages << Page.new(@site, dir, title, desc, body)
    end

    def nearby(cat, sido, city, list)
      pts = list.filter_map { |i| WooaHub.point(i) }
      return [] if pts.empty?

      center = [pts.sum { |p| p[0] } / pts.size, pts.sum { |p| p[1] } / pts.size]
      cands = @by_cat[cat].reject { |i| i[:sido] == sido && (i[:city] == city || i[:city].start_with?("#{city} ")) }
      cands.filter_map { |i| (p = WooaHub.point(i)) && [WooaHub.km(center, p), i] }
           .select { |d, _| d <= 40 }
           .min_by(6, &:first)
    end

    def other_cities(sido, sido_slug, city)
      links = (@cities_by_sido[sido] || []).filter_map do |_, other|
        [other, @hubs[[sido, other]].size, city_url(sido_slug, other)] unless other == city
      end
      return '' if links.empty?

      %(<div class="hub-section"><h2>#{WooaHub.h(sido)} 다른 시군구</h2>#{WooaHub.chips(links.sort_by { |l| l[0] })}</div>)
    end

    def breadcrumb(sido, sido_slug, *rest)
      s = +%(<nav class="breadcrumb"><a href="/">홈</a><span>›</span><a href="/region/#{WooaHub.h(sido_slug)}/">#{WooaHub.h(sido)}</a>)
      rest.each do |label, url|
        s << '<span>›</span>'
        s << (url ? %(<a href="#{WooaHub.h(url)}">#{WooaHub.h(label)}</a>) : %(<span>#{WooaHub.h(label)}</span>))
      end
      s << '</nav>'
    end

    def header(title, sub)
      %(<div class="hub-header"><h1>#{WooaHub.h(title)}</h1><p>#{WooaHub.h(sub)}</p></div>)
    end

    def source_note
      %(<p class="hub-note">#{WooaHub.h(@conf[:source])}</p>)
    end
  end
end
