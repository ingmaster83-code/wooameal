require 'json'

module Jekyll
  module MealUtil
    def self.load_json(site, path)
      file = File.join(site.source, path)
      return [] unless File.exist?(file)
      JSON.parse(File.read(file, encoding: 'utf-8'))
    rescue => e
      Jekyll.logger.warn "MealGenerator:", "#{path} 로드 실패: #{e.message}"
      []
    end

    def self.rawdata_dir(site)
      File.join(site.source, '_rawdata')
    end
  end

  # ── 데이터 로드 (한 번만) ──────────────────────────────
  class SchoolDataGenerator < Generator
    safe true
    priority :highest

    def generate(site)
      return if site.data['school_all']

      dir = MealUtil.rawdata_dir(site)
      shard_files = Dir.glob(File.join(dir, 'schools_*.json'))
      all_schools = []
      by_do = Hash.new { |h, k| h[k] = [] }

      shard_files.each do |f|
        do_short = File.basename(f, '.json').sub('schools_', '')
        items = JSON.parse(File.read(f, encoding: 'utf-8'))
        by_do[do_short] = items
        all_schools.concat(items)
      end

      site.data['school_all'] = all_schools
      site.data['school_by_do'] = by_do
      sched = MealUtil.load_json(site, '_rawdata/schedule.json')
      site.data['schedule'] = sched.is_a?(Hash) ? sched : {}
      exam = MealUtil.load_json(site, '_rawdata/exam.json')
      site.data['exam_codes'] = {}
      if exam.is_a?(Hash)
        exam.each { |code, exs| site.data['exam_codes'][code] = true if exs.any? { |e| e['r'].any? { |r| !r[3].to_s.empty? } } }
      end
      Jekyll.logger.info "MealGenerator:", "총 #{all_schools.size}개 학교 로드 (#{by_do.size}개 시도)"
    end
  end

  # ── 시도 인덱스 페이지 ─────────────────────────────────
  class DoIndexPageGenerator < Generator
    safe true
    priority :normal

    def generate(site)
      by_do = site.data['school_by_do'] || {}
      by_do.each do |do_short, schools|
        site.pages << DoIndexPage.new(site, do_short, schools)
      end
      Jekyll.logger.info "MealGenerator:", "시도 페이지 #{by_do.size}개 생성"
    end
  end

  class DoIndexPage < Page
    def initialize(site, do_short, schools)
      @site = site
      @base = site.source
      @dir  = "region/#{do_short}"
      @name = 'index.html'
      self.process(@name)
      self.read_yaml(File.join(@base, '_layouts'), 'do.html')

      by_sigungu = Hash.new(0)
      schools.each { |s| by_sigungu[s['sigungu']] += 1 }
      sigungu_list = by_sigungu.map { |name, cnt| { 'name' => name, 'count' => cnt } }.sort_by { |s| -s['count'] }

      self.data['doShort'] = do_short
      self.data['sigunguList'] = sigungu_list
      self.data['totalCount'] = schools.size
      self.data['layout'] = 'do'
      self.data['title'] = "#{do_short} 학교 급식 식단표 — 시군구별 목록"
      self.data['description'] = "#{do_short} 지역 학교 #{schools.size}곳의 급식 식단표를 시군구별로 확인하세요."
    end
  end

  # ── 시군구 페이지 ──────────────────────────────────────
  class SigunguPageGenerator < Generator
    safe true
    priority :normal

    def generate(site)
      by_do = site.data['school_by_do'] || {}
      count = 0
      by_do.each do |do_short, schools|
        grouped = Hash.new { |h, k| h[k] = [] }
        schools.each { |s| grouped[s['sigungu']] << s }
        grouped.each do |sigungu, list|
          site.pages << SigunguPage.new(site, do_short, sigungu, list)
          count += 1
        end
      end
      Jekyll.logger.info "MealGenerator:", "시군구 페이지 #{count}개 생성"
    end
  end

  class SigunguPage < Page
    def initialize(site, do_short, sigungu, schools)
      @site = site
      @base = site.source
      @dir  = "region/#{do_short}/#{sigungu}"
      @name = 'index.html'
      self.process(@name)
      self.read_yaml(File.join(@base, '_layouts'), 'sigungu.html')

      self.data['doShort'] = do_short
      self.data['sigungu'] = sigungu
      self.data['schools'] = schools.sort_by { |s| s['schoolName'] }
      self.data['totalCount'] = schools.size
      self.data['layout'] = 'sigungu'
      self.data['title'] = "#{do_short} #{sigungu} 학교 급식 식단표 목록 (#{schools.size}곳)"
      self.data['description'] = "#{do_short} #{sigungu} 학교 #{schools.size}곳의 급식 식단표와 칼로리·영양정보를 확인하세요."
    end
  end

  # ── 개별 학교 상세 페이지 ──────────────────────────────
  class SchoolPageGenerator < Generator
    safe true
    priority :normal

    def generate(site)
      all_schools = site.data['school_all'] || []
      all_schools.each { |s| site.pages << SchoolPage.new(site, s) }
      Jekyll.logger.info "MealGenerator:", "학교 상세 페이지 #{all_schools.size}개 생성"
    end
  end

  class SchoolPage < Page
    def initialize(site, s)
      @site = site
      @base = site.source
      @dir  = "school/#{s['slug']}"
      @name = 'index.html'
      self.process(@name)
      self.read_yaml(File.join(@base, '_layouts'), 'school.html')

      meals = s['meals'] || []
      by_month = Hash.new { |h, k| h[k] = [] }
      meals.each do |m|
        next unless m['d'] && m['d'].length == 8
        ym = "#{m['d'][0,4]}-#{m['d'][4,2]}"
        by_month[ym] << m
      end
      month_list = by_month.keys.sort

      self.data.merge!(s)
      self.data['mealsByMonth'] = month_list.map { |ym| { 'ym' => ym, 'items' => by_month[ym] } }
      self.data['layout'] = 'school'
      label = WooaSchoolLabel.label(s['schoolName'])
      self.data['schoolLabel'] = label
      rec = (site.data['schedule'] || {})[s['code']]
      if rec && rec['ev'] && !rec['ev'].empty? && rec['s'] && !rec['s'].empty?
        self.data['hasSched'] = true
        self.data['schedAy'] = rec['ay']
        self.data['schedTx'] = SchedUtil.texts(rec['s'])
      end
      self.data['hasExam'] = true if (site.data['exam_codes'] || {})[s['code']]
      org = s['origin'] || []
      mj = s['majors'] || []
      self.data['hasOrigin'] = true unless org.empty?
      unless mj.empty?
        groups = {}
        mj.each { |dn, ord, nm| (groups["#{dn == '야간' ? '야간 ' : ''}#{ord}"] ||= []) << nm }
        self.data['majorGroups'] = groups.map { |k, v| { 'g' => k, 'names' => v.uniq } }
        # 일반고의 '공통과정·인문사회과정' 같은 내용은 정보가치가 낮아, 특성화·공업계·상업계 등 학과가 있는 학교만 노출
        self.data['hasMajor'] = true if mj.any? { |r| r[1] != '일반계' }
      end
      suffix = org.empty? ? '' : '·원산지'
      self.data['title'] = "#{label} 급식 식단표 — 이번주 메뉴·칼로리#{suffix} | #{s['doShort']} #{s['sigungu']}"
      cnt = meals.size
      extra = cnt > 0 ? "최근 #{cnt}건의 급식 메뉴와 칼로리 정보를 " : "급식 정보를 "
      desc = "#{s['doShort']} #{s['sigungu']} #{label} 급식 식단표. #{extra}확인하세요."
      unless org.empty?
        top = org.first(3).map { |k, v| "#{k.sub(/\(종류\)/, '')} #{v}" }.join(', ')
        desc = "#{s['doShort']} #{s['sigungu']} #{label} 급식 식단표·칼로리·원산지(#{top} 등)를 확인하세요."
      end
      if self.data['hasMajor']
        desc = (desc + " 학과: " + self.data['majorGroups'].flat_map { |g| g['names'] }.uniq.first(4).join('·'))[0, 160]
      end
      self.data['description'] = desc
    end
  end
end
