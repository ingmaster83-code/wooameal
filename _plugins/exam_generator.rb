require 'json'
require 'date'

module Jekyll
  # ── 학교별 시험 과목·시험 시간표 페이지: /school/{slug}/exam/ ─────────────
  # _rawdata/exam.json (fetch_school_exam.py) 에 과목이 하나라도 있는 중·고등학교만 만든다.
  class ExamGenerator < Generator
    safe true
    priority :low

    def generate(site)
      exam = MealUtil.load_json(site, '_rawdata/exam.json')
      return unless exam.is_a?(Hash) && !exam.empty?
      schools = (site.data['school_all'] || []).group_by { |s| s['code'] }
      sched = site.data['schedule'] || {}
      cnt = 0
      exam.each do |code, exams|
        sc = (schools[code] || []).first
        next unless sc
        next unless exams.any? { |e| e['r'].any? { |r| !r[3].to_s.empty? } }
        site.pages << ExamPage.new(site, sc, exams, (sched[code] || {})['ay'])
        cnt += 1
      end
      Jekyll.logger.info 'ExamGenerator:', "시험 과목 페이지 #{cnt}개"
    end
  end

  class ExamPage < Page
    WD = %w[일 월 화 수 목 금 토].freeze

    def initialize(site, sc, exams, ay)
      @site = site; @base = site.source
      @dir = "school/#{sc['slug']}/exam"; @name = 'index.html'
      process(@name)
      read_yaml(File.join(@base, '_layouts'), 'exam.html')

      name = WooaSchoolLabel.label(sc['schoolName'])
      loc = "#{sc['doShort']} #{sc['sigungu']}"
      blocks = exams.sort_by { |e| e['a'] }.map { |e| block(e) }.select { |b| b['hasSubject'] }

      faq = []
      blocks.each do |b|
        subj = b['subjects'].first(14).join(', ')
        faq << { 'q' => "#{name} #{b['name']} 시험 과목은 무엇인가요?",
                 'a' => "#{name}의 #{b['label']} #{b['name']}(#{b['period']}) 시험 과목은 #{subj}#{b['subjects'].size > 14 ? ' 등' : ''}입니다. 학년·날짜·교시별 시험 시간표는 위 표에서 확인하세요." }
      end
      faq = faq.first(4)
      faq << { 'q' => "#{name} 시험 시간표는 어디서 가져왔나요?",
               'a' => "학교가 나이스(NEIS) 교육정보 개방포털에 등록한 시간표 중 시험 칸만 정리한 것입니다. 시험 과목·교시는 학교 사정에 따라 바뀔 수 있으니 학교 공지로 꼭 확인하세요." }

      main = blocks.last
      today = Date.today.to_s
      upcoming = blocks.find { |b| b['to'] >= today } || blocks.last
      pick = upcoming
      subj_txt = pick['subjects'].first(8).join('·')
      subj_txt += ' 등' if pick['subjects'].size > 8

      data.merge!(sc.reject { |k, _| %w[meals mealsByMonth].include?(k) })
      data['layout'] = 'exam'
      data['schoolLabel'] = name
      data['ay'] = ay
      data['exams'] = blocks
      data['faq'] = faq
      data['title'] = "#{name} 시험과목·시험기간 #{ay}학년도 — 중간고사·기말고사 시간표 | #{loc}"
      data['description'] = "#{loc} #{name} #{ay}학년도 #{pick['label']} #{pick['name']} #{pick['period']}. 시험과목 #{subj_txt}. 학년별 날짜·교시 시험 시간표."[0, 158]
    end

    def block(e)
      by_grade = Hash.new { |h, k| h[k] = Hash.new { |h2, k2| h2[k2] = [] } }
      subs = []
      e['r'].each do |d, g, p, s|
        by_grade[g][d] << { 'p' => p, 's' => s }
        subs.concat(s.split(' · ')) unless s.empty?
      end
      grades = by_grade.keys.sort.map do |g|
        days = by_grade[g].keys.sort.map do |d|
          x = Date.strptime(d, '%Y-%m-%d')
          { 'date' => "#{x.month}월 #{x.day}일(#{WD[x.wday]})", 'items' => by_grade[g][d].sort_by { |i| i['p'] } }
        end
        { 'g' => g.to_s.empty? ? '전학년' : "#{g}학년", 'days' => days }
      end
      a = Date.strptime(e['a'], '%Y-%m-%d'); b = Date.strptime(e['b'], '%Y-%m-%d')
      period = a == b ? "#{a.month}.#{a.day}" : "#{a.month}.#{a.day}~#{b.month}.#{b.day}"
      sem = a.month >= 3 && a.month <= 7 ? '1학기' : '2학기'
      { 'name' => e['n'], 'label' => sem, 'period' => period, 'from' => e['a'], 'to' => e['b'],
        'grades' => grades, 'subjects' => subs.uniq, 'hasSubject' => !subs.empty? }
    end
  end
end
