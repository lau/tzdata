defmodule Tzdata.PeriodBuilderTest do
  use ExUnit.Case, async: true
  import Tzdata.PeriodBuilder

  @fixtures_dir "test/tzdata_fixtures/"
  @source_data_dir "#{@fixtures_dir}source_data/"

  @doc "Convert an ISO time to Gregorian seconds"
  defmacro sigil_G({:<<>>, _, [string]}, []) do
    string
    |> from_iso8601
    |> :calendar.datetime_to_gregorian_seconds()
    |> Macro.escape()
  end

  defp from_iso8601(
         <<year::4-bytes, ?-, month::2-bytes, ?-, day::2-bytes, ?T, hour::2-bytes, ?:,
           min::2-bytes, ?:, sec::2-bytes>>
       ) do
    {year, ""} = Integer.parse(year)
    {month, ""} = Integer.parse(month)
    {day, ""} = Integer.parse(day)
    {hour, ""} = Integer.parse(hour)
    {min, ""} = Integer.parse(min)
    {sec, ""} = Integer.parse(sec)
    {{year, month, day}, {hour, min, sec}}
  end

  setup_all do
    {:ok, map} = Tzdata.BasicDataMap.from_files_in_dir(@source_data_dir)
    {:ok, %{map: map}}
  end

  def convert(utc) do
    case utc do
      atom when is_atom(utc) ->
        atom

      utc ->
        :calendar.gregorian_seconds_to_datetime(utc)
        |> NaiveDateTime.from_erl!()
    end
  end

  def test_for_overlaps(map, location) do
    result =
      calc_periods(map, location)
      |> Enum.reduce_while(nil, fn period, last ->
        %{from: %{utc: from_utc}, until: %{utc: until_utc}, zone_abbr: zone_abbr} = period
        # preconditions
        # period can't start at :max
        assert from_utc != :max
        # period can't finish at :min
        assert until_utc != :min

        assert from_utc == :min || until_utc == :max || from_utc < until_utc,
               # 'from' must precede 'until' time
               "#{location}: #{convert(from_utc)}UTC >= #{convert(until_utc)}UTC"

        case last do
          nil ->
            {:cont, {:ok, period}}

          {:ok, last} ->
            # check if this period overlaps with prior period
            if last.until.utc != from_utc do
              {:halt,
               {:error,
                "Location #{location}: #{convert(last.from.utc)}UTC..#{convert(last.until.utc)}UTC #{last.zone_abbr}" <>
                  "... is non-sequential with ..." <>
                  "#{convert(from_utc)}UTC..#{convert(until_utc)}UTC #{zone_abbr}"}}
            else
              {:cont, {:ok, period}}
            end
        end
      end)

    assert {:ok, _last} = result
  end

  describe "special case time zones with overlap" do
    setup do
      {:ok, map} = Tzdata.BasicDataMap.from_single_file_in_dir(@fixtures_dir, "rule_overlap")
      {:ok, %{map: map}}
    end

    test "will handle coincidence of a rule time change with a subsequent time change", %{
      map: map
    } do
      [
        "America/Whitehorse",
        "America/Santiago",
        "Pacific/Easter",
        "Pacific/Easter",
        "Bahia/Banderas",
        "Asia/Gaza",
        "Africa/Cairo",
        "America/Argentina/Buenos_Aires"
      ]
      |> Enum.each(&test_for_overlaps(map, &1))
    end
  end

  test "source data has no time period overlaps", %{map: map} do
    map.zone_list
    |> Enum.each(&test_for_overlaps(map, &1))
  end

  test "can calculate for zones with one line", %{map: map} do
    periods = calc_periods(map, "Etc/UTC")

    assert periods == [
             %{
               std_off: 0,
               utc_off: 0,
               zone_abbr: "UTC",
               from: %{utc: :min, standard: :min, wall: :min},
               until: %{utc: :max, standard: :max, wall: :max}
             }
           ]

    periods = calc_periods(map, "Etc/GMT-10")

    assert periods == [
             %{
               std_off: 0,
               utc_off: 36000,
               zone_abbr: "+10",
               from: %{utc: :min, standard: :min, wall: :min},
               until: %{utc: :max, standard: :max, wall: :max}
             }
           ]
  end

  test "uses +00 as the %z abbreviation for a zero offset", %{map: map} do
    periods = calc_periods(map, "Atlantic/Azores")
    abbrs = periods |> Enum.filter(&(&1.utc_off + &1.std_off == 0)) |> Enum.map(& &1.zone_abbr)

    assert "+00" in abbrs
    refute "00" in abbrs
  end

  test "can calculate for zones with multiple lines", %{map: map} do
    periods = calc_periods(map, "Africa/Abidjan")
    assert [first, second] = periods

    assert first == %{
             std_off: 0,
             utc_off: -968,
             zone_abbr: "LMT",
             from: %{utc: :min, standard: :min, wall: :min},
             until: %{
               utc: ~G[1912-01-01T00:16:08],
               standard: ~G[1912-01-01T00:00:00],
               wall: ~G[1912-01-01T00:00:00]
             }
           }

    assert second == %{
             std_off: 0,
             utc_off: 0,
             zone_abbr: "GMT",
             from: %{
               utc: ~G[1912-01-01T00:16:08],
               standard: ~G[1912-01-01T00:16:08],
               wall: ~G[1912-01-01T00:16:08]
             },
             until: %{utc: :max, standard: :max, wall: :max}
           }
  end

  test "can calculate for zones with static offset rules", %{map: map} do
    periods = calc_periods(map, "Atlantic/Cape_Verde")
    assert [_lmt, _cvt_1, cvst, cvt_2, _cvt_3] = periods

    assert cvst == %{
             std_off: 3600,
             utc_off: -7200,
             zone_abbr: "-01",
             from: %{
               utc: ~G[1942-09-01T02:00:00],
               standard: ~G[1942-09-01T00:00:00],
               wall: ~G[1942-09-01T01:00:00]
             },
             until: %{
               utc: ~G[1945-10-15T01:00:00],
               standard: ~G[1945-10-14T23:00:00],
               wall: ~G[1945-10-15T00:00:00]
             }
           }

    assert cvt_2 == %{
             std_off: 0,
             utc_off: -7200,
             zone_abbr: "-02",
             from: %{
               utc: ~G[1945-10-15T01:00:00],
               standard: ~G[1945-10-14T23:00:00],
               wall: ~G[1945-10-14T23:00:00]
             },
             until: %{
               utc: ~G[1975-11-25T04:00:00],
               standard: ~G[1975-11-25T02:00:00],
               wall: ~G[1975-11-25T02:00:00]
             }
           }
  end

  test "can calculate simple DST rules going into the future", %{map: map} do
    periods = calc_periods(map, "Antarctica/Troll")
    [_zzz, std_1, dst_1, std_2 | _] = periods

    assert std_1 == %{
             std_off: 0,
             utc_off: 0,
             zone_abbr: "+00",
             from: %{
               utc: ~G[2005-02-12T00:00:00],
               standard: ~G[2005-02-12T00:00:00],
               wall: ~G[2005-02-12T00:00:00]
             },
             until: %{
               utc: ~G[2005-03-27T01:00:00],
               standard: ~G[2005-03-27T01:00:00],
               wall: ~G[2005-03-27T01:00:00]
             }
           }

    assert dst_1 == %{
             std_off: 7200,
             utc_off: 0,
             zone_abbr: "+02",
             from: %{
               utc: ~G[2005-03-27T01:00:00],
               standard: ~G[2005-03-27T01:00:00],
               wall: ~G[2005-03-27T03:00:00]
             },
             until: %{
               utc: ~G[2005-10-30T01:00:00],
               standard: ~G[2005-10-30T01:00:00],
               wall: ~G[2005-10-30T03:00:00]
             }
           }

    assert std_2 == %{
             std_off: 0,
             utc_off: 0,
             zone_abbr: "+00",
             from: %{
               utc: ~G[2005-10-30T01:00:00],
               standard: ~G[2005-10-30T01:00:00],
               wall: ~G[2005-10-30T01:00:00]
             },
             until: %{
               utc: ~G[2006-03-26T01:00:00],
               standard: ~G[2006-03-26T01:00:00],
               wall: ~G[2006-03-26T01:00:00]
             }
           }

    # 40 years, 2 DST transitions per year
    assert length(periods) > 80
  end

  test "calculate periods for zone where last line has no rules", %{map: map} do
    assert [_, _] = calc_periods(map, "Africa/Abidjan")
  end

  test "calculates correct abbreviation when changing no rule", %{map: map} do
    periods = calc_periods(map, "America/Chihuahua")
    # changed from static CST to CST/CDT at the start of 1996
    assert Enum.at(periods, 6) ==
             %{
               std_off: 0,
               utc_off: -21600,
               zone_abbr: "CST",
               from: %{
                 wall: ~G[1932-04-01T01:00:00],
                 standard: ~G[1932-04-01T01:00:00],
                 utc: ~G[1932-04-01T07:00:00]
               },
               until: %{
                 wall: ~G[1996-04-07T02:00:00],
                 standard: ~G[1996-04-07T02:00:00],
                 utc: ~G[1996-04-07T08:00:00]
               }
             }

    assert Enum.at(periods, 7) ==
             %{
               std_off: 3600,
               utc_off: -21600,
               zone_abbr: "CDT",
               from: %{
                 wall: ~G[1996-04-07T03:00:00],
                 standard: ~G[1996-04-07T02:00:00],
                 utc: ~G[1996-04-07T08:00:00]
               },
               until: %{
                 wall: ~G[1996-10-27T02:00:00],
                 standard: ~G[1996-10-27T01:00:00],
                 utc: ~G[1996-10-27T07:00:00]
               }
             }

    assert Enum.at(periods, 8) ==
             %{
               std_off: 0,
               utc_off: -21600,
               zone_abbr: "CST",
               from: %{
                 wall: ~G[1996-10-27T01:00:00],
                 standard: ~G[1996-10-27T01:00:00],
                 utc: ~G[1996-10-27T07:00:00]
               },
               until: %{
                 wall: ~G[1997-04-06T02:00:00],
                 standard: ~G[1997-04-06T02:00:00],
                 utc: ~G[1997-04-06T08:00:00]
               }
             }
  end

  test "can handle DST rules that aren't active for a year", %{map: map} do
    periods = calc_periods(map, "America/Regina")
    # -7:00 (no offset) in Sep 1905, since there was no Canadian DST utnil 1918
    [_lmt, mst_1905_to_1918, mdt_1918, mst_1918_to_1930 | _] = periods

    assert mst_1905_to_1918 == %{
             std_off: 0,
             utc_off: -25200,
             zone_abbr: "MST",
             from: %{
               wall: ~G[1905-08-31T23:58:36],
               standard: ~G[1905-08-31T23:58:36],
               utc: ~G[1905-09-01T06:58:36]
             },
             until: %{
               wall: ~G[1918-04-14T02:00:00],
               standard: ~G[1918-04-14T02:00:00],
               utc: ~G[1918-04-14T09:00:00]
             }
           }

    assert mdt_1918 == %{
             std_off: 3600,
             utc_off: -25200,
             zone_abbr: "MDT",
             from: %{
               wall: ~G[1918-04-14T03:00:00],
               standard: ~G[1918-04-14T02:00:00],
               utc: ~G[1918-04-14T09:00:00]
             },
             until: %{
               wall: ~G[1918-10-27T02:00:00],
               standard: ~G[1918-10-27T01:00:00],
               utc: ~G[1918-10-27T08:00:00]
             }
           }

    assert mst_1918_to_1930 == %{
             std_off: 0,
             utc_off: -25200,
             zone_abbr: "MST",
             from: %{
               wall: ~G[1918-10-27T01:00:00],
               standard: ~G[1918-10-27T01:00:00],
               utc: ~G[1918-10-27T08:00:00]
             },
             until: %{
               wall: ~G[1930-05-04T00:00:00],
               standard: ~G[1930-05-04T00:00:00],
               utc: ~G[1930-05-04T07:00:00]
             }
           }
  end

  test "can calculate zones which start with a named rule" do
    # `CET` is no longer a standalone zone line in current tzdata (see
    # test/tzdata_fixtures/cet_backward_compat), so it's loaded from its own
    # fixture here instead of the shared `map`.
    {:ok, map} =
      Tzdata.BasicDataMap.from_single_file_in_dir("test/tzdata_fixtures", "cet_backward_compat")

    [cet, cest | _] = calc_periods(map, "CET")

    assert cet == %{
             std_off: 0,
             utc_off: 3600,
             zone_abbr: "CET",
             from: %{wall: :min, standard: :min, utc: :min},
             until: %{
               wall: ~G[1916-04-30T23:00:00],
               standard: ~G[1916-04-30T23:00:00],
               utc: ~G[1916-04-30T22:00:00]
             }
           }

    assert cest == %{
             std_off: 3600,
             utc_off: 3600,
             zone_abbr: "CEST",
             from: %{
               wall: ~G[1916-05-01T00:00:00],
               standard: ~G[1916-04-30T23:00:00],
               utc: ~G[1916-04-30T22:00:00]
             },
             until: %{
               wall: ~G[1916-10-01T01:00:00],
               standard: ~G[1916-10-01T00:00:00],
               utc: ~G[1916-09-30T23:00:00]
             }
           }
  end

  test "handles rules which end with a DST transition", %{map: map} do
    periods = calc_periods(map, "Asia/Tokyo")
    [last_dst, last_jst] = Enum.take(periods, -2)

    assert last_dst == %{
             std_off: 3600,
             utc_off: 32400,
             zone_abbr: "JDT",
             from: %{
               wall: ~G[1951-05-06T01:00:00],
               standard: ~G[1951-05-06T00:00:00],
               utc: ~G[1951-05-05T15:00:00]
             },
             until: %{
               wall: ~G[1951-09-09T01:00:00],
               standard: ~G[1951-09-09T00:00:00],
               utc: ~G[1951-09-08T15:00:00]
             }
           }

    assert last_jst == %{
             std_off: 0,
             utc_off: 32400,
             zone_abbr: "JST",
             from: %{
               wall: ~G[1951-09-09T00:00:00],
               standard: ~G[1951-09-09T00:00:00],
               utc: ~G[1951-09-08T15:00:00]
             },
             until: %{wall: :max, standard: :max, utc: :max}
           }
  end

  test "handles DST transitions at the same time as zone transitions", %{map: map} do
    periods = calc_periods(map, "America/Argentina/Buenos_Aires")

    # On 1999-10-03 the zone line's base offset changes from -3:00 to -4:00
    # at the exact same wall-clock instant a DST rule adds back +1:00 (net
    # offset unchanged) - real IANA data (verified via `zdump`) shows a
    # direct -03(std) -> -03(dst) transition with no intermediate offset.
    assert Enum.at(periods, 55) == %{
             std_off: 0,
             utc_off: -10800,
             zone_abbr: "-03",
             from: %{
               utc: ~G[1993-03-07T02:00:00],
               standard: ~G[1993-03-06T23:00:00],
               wall: ~G[1993-03-06T23:00:00]
             },
             until: %{
               utc: ~G[1999-10-03T03:00:00],
               standard: ~G[1999-10-03T00:00:00],
               wall: ~G[1999-10-03T00:00:00]
             }
           }

    assert Enum.at(periods, 56) == %{
             std_off: 3600,
             utc_off: -14400,
             zone_abbr: "-03",
             from: %{
               utc: ~G[1999-10-03T03:00:00],
               standard: ~G[1999-10-02T23:00:00],
               wall: ~G[1999-10-03T00:00:00]
             },
             until: %{
               utc: ~G[2000-03-03T03:00:00],
               standard: ~G[2000-03-02T23:00:00],
               wall: ~G[2000-03-03T00:00:00]
             }
           }
  end

  test "a rule from an earlier year can be in effect when a zone line starts", %{map: map} do
    find_period = fn zone, instant ->
      calc_periods(map, zone)
      |> Enum.find(fn p ->
        p.from.utc != :min and p.until.utc != :max and
          p.from.utc <= instant and instant < p.until.utc
      end)
    end

    # The zone line starting 1944-04-01 uses the US rules, whose last change
    # was war time (MWT) in 1942. `zdump America/Phoenix` shows MWT from
    # 1944-04-01 07:01 UTC to 1944-10-01 06:01 UTC.
    period = find_period.("America/Phoenix", ~G[1944-06-01T00:00:00])
    assert period.zone_abbr == "MWT"
    assert period.utc_off + period.std_off == -21600
    assert period.from.utc == ~G[1944-04-01T07:01:00]
    assert period.until.utc == ~G[1944-10-01T06:01:00]

    # The zone line starting 1941-04-07 23:00 uses the C-Eur rules, whose
    # last change was summer time from 1940-04-01. `zdump Europe/Budapest`
    # shows CEST from 1941-04-07 22:00 UTC to 1942-11-02 01:00 UTC.
    period = find_period.("Europe/Budapest", ~G[1942-01-01T00:00:00])
    assert period.zone_abbr == "CEST"
    assert period.utc_off + period.std_off == 7200
    assert period.from.utc == ~G[1941-04-07T22:00:00]
    assert period.until.utc == ~G[1942-11-02T01:00:00]
  end

  # The expected values in the next three tests are the same as zic's.
  test "drops a period that the local clock never gets past", %{map: map} do
    # The zone line switches to US rules at 02:00 EST and the US rules switch to
    # DST at 02:00 CST the same day. There is no hour of CST in between.
    [est, cdt] =
      calc_periods(map, "America/Indiana/Knox")
      |> Enum.filter(&(&1.until.utc in [~G[2006-04-02T07:00:00], ~G[2006-10-29T07:00:00]]))

    assert {est.zone_abbr, est.utc_off, est.std_off} == {"EST", -18000, 0}

    assert cdt == %{
             std_off: 3600,
             utc_off: -21600,
             zone_abbr: "CDT",
             from: %{
               utc: ~G[2006-04-02T07:00:00],
               standard: ~G[2006-04-02T01:00:00],
               wall: ~G[2006-04-02T02:00:00]
             },
             until: %{
               utc: ~G[2006-10-29T07:00:00],
               standard: ~G[2006-10-29T01:00:00],
               wall: ~G[2006-10-29T02:00:00]
             }
           }

    for {zone, from, abbr, total_off} <- [
          {"America/Iqaluit", ~G[1999-10-31T06:00:00], "CST", -21600},
          {"America/Santiago", ~G[1927-09-01T04:42:45], "-04", -14400},
          # stays on +05 until October 1997, without an hour of +04 in March
          {"Asia/Tbilisi", ~G[1996-03-30T20:00:00], "+05", 18000},
          {"Europe/Berlin", ~G[1945-05-24T00:00:00], "CEMT", 10800}
        ] do
      period = calc_periods(map, zone) |> Enum.find(&(&1.from.utc == from))
      assert {zone, period.zone_abbr, period.utc_off + period.std_off} == {zone, abbr, total_off}
      test_for_overlaps(map, zone)
    end

    tbilisi = calc_periods(map, "Asia/Tbilisi")
    assert Enum.any?(tbilisi, &(&1.until.utc == ~G[1997-10-25T19:00:00]))
    refute Enum.any?(tbilisi, &(&1.from.utc == ~G[1997-03-29T20:00:00]))
  end

  test "a zone line does not inherit the letter of another rule set", %{map: map} do
    # Shanghai was on CDT (Shang rules) when the zone line with PRC rules started.
    # The first PRC rule is from 1986, so until then it is CST.
    period =
      calc_periods(map, "Asia/Shanghai") |> Enum.find(&(&1.from.utc == ~G[1949-05-27T15:00:00]))

    assert period.until.utc == ~G[1986-05-03T18:00:00]
    assert {period.zone_abbr, period.utc_off, period.std_off} == {"CST", 28800, 0}
  end

  test "uses the seconds of a zone line's until time", %{map: map} do
    assert [%{until: %{utc: ~G[1867-10-19T00:31:13]}} | _] = calc_periods(map, "America/Juneau")

    assert [_, %{zone_abbr: "BMT", until: %{utc: ~G[1892-05-01T00:00:00]}} | _] =
             calc_periods(map, "Europe/Brussels")
  end

  test "no zone periods go back in time", %{map: map} do
    invalid_periods =
      for zone <- map.zone_list,
          period <- calc_periods(map, zone),
          period.from.utc != :min,
          period.until.utc != :max,
          period.from.utc >= period.until.utc do
        {zone, period}
      end

    assert invalid_periods == []
  end

  describe "zone line whose rules end before the zone line does (tzdata 2026c Morocco)" do
    setup do
      {:ok, map} =
        Tzdata.BasicDataMap.from_single_file_in_dir("test/tzdata_fixtures", "morocco_2026c")

      {:ok, %{map: map}}
    end

    # In 2026c, Morocco's DST rules stop in March 2026, but the zone line using them
    # runs until 20 September 2026, when Morocco switches to permanent UTC. Previously
    # the builder ended the zone line at the last rule transition (March), dropping the
    # +01 span from March to September and starting permanent UTC six months too early.
    test "keeps the +01 span after the last rule and switches to permanent UTC on 2026-09-20", %{
      map: map
    } do
      for zone <- ["Africa/Casablanca", "Africa/El_Aaiun"] do
        [ramadan, west, permanent] = calc_periods(map, zone) |> Enum.take(-3)

        # Ramadan 2026: back to +00 until the last Morocco rule fires
        assert ramadan.utc_off + ramadan.std_off == 0
        assert ramadan.until.utc == ~G[2026-03-22T02:00:00]

        # The previously-dropped span: +01 from the last rule until the zone line ends
        assert west == %{
                 std_off: 0,
                 utc_off: 3600,
                 zone_abbr: "+01",
                 from: %{
                   utc: ~G[2026-03-22T02:00:00],
                   standard: ~G[2026-03-22T03:00:00],
                   wall: ~G[2026-03-22T03:00:00]
                 },
                 until: %{
                   utc: ~G[2026-09-20T01:00:00],
                   standard: ~G[2026-09-20T02:00:00],
                   wall: ~G[2026-09-20T02:00:00]
                 }
               }

        # Permanent UTC from the zone line's end, forever
        assert permanent == %{
                 std_off: 0,
                 utc_off: 0,
                 zone_abbr: "+00",
                 from: %{
                   utc: ~G[2026-09-20T01:00:00],
                   standard: ~G[2026-09-20T01:00:00],
                   wall: ~G[2026-09-20T01:00:00]
                 },
                 until: %{utc: :max, standard: :max, wall: :max}
               }
      end
    end

    test "reports +01 (not UTC) in the middle of the dropped span", %{map: map} do
      # 2026-06-15T12:00:00 UTC falls between the last rule (March) and the switch (September).
      instant = ~G[2026-06-15T12:00:00]

      for zone <- ["Africa/Casablanca", "Africa/El_Aaiun"] do
        period =
          calc_periods(map, zone)
          |> Enum.find(fn p ->
            p.from.utc != :min and p.until.utc != :max and
              p.from.utc <= instant and instant < p.until.utc
          end)

        assert period.utc_off + period.std_off == 3600
      end
    end

    test "produces no overlapping or backwards periods", %{map: map} do
      test_for_overlaps(map, "Africa/Casablanca")
      test_for_overlaps(map, "Africa/El_Aaiun")
    end
  end

  # Periods overlapping [from, until), as {from_utc, until_utc, utc_off, std_off, zone_abbr}
  defp periods_between(map, zone, from, until) do
    calc_periods(map, zone)
    |> Enum.filter(fn p ->
      (p.until.utc == :max or p.until.utc > from) and (p.from.utc == :min or p.from.utc < until)
    end)
    |> Enum.map(&{&1.from.utc, &1.until.utc, &1.utc_off, &1.std_off, &1.zone_abbr})
  end

  describe "tzdata 2026e/2026f changes" do
    # In 2026e Manitoba moves to permanent -05 (EST). It is modelled with a temporary
    # "CDT" zone line ending on 2026-11-01 at 02:00 wall time, the same moment the
    # Canada fall-back rule fires, so no CST hour may appear in between.
    test "America/Winnipeg stays on -05 from CDT into permanent EST" do
      {:ok, map} =
        Tzdata.BasicDataMap.from_single_file_in_dir("test/tzdata_fixtures", "winnipeg_2026f")

      assert periods_between(map, "America/Winnipeg", ~G[2026-01-01T00:00:00], :max) == [
               {~G[2025-11-02T07:00:00], ~G[2026-03-08T08:00:00], -21600, 0, "CST"},
               {~G[2026-03-08T08:00:00], ~G[2026-11-01T07:00:00], -21600, 3600, "CDT"},
               {~G[2026-11-01T07:00:00], :max, -18000, 0, "EST"}
             ]

      test_for_overlaps(map, "America/Winnipeg")
    end

    # In 2026f Cuba does not fall back on 2026-11-01 and stays on -04 until 2027-11-07.
    test "America/Havana stays on CDT through 2027-11-07" do
      {:ok, map} =
        Tzdata.BasicDataMap.from_single_file_in_dir("test/tzdata_fixtures", "cuba_2026f")

      assert periods_between(
               map,
               "America/Havana",
               ~G[2026-01-01T00:00:00],
               ~G[2028-11-01T00:00:00]
             ) == [
               {~G[2025-11-02T05:00:00], ~G[2026-03-08T05:00:00], -18000, 0, "CST"},
               {~G[2026-03-08T05:00:00], ~G[2027-11-07T05:00:00], -18000, 3600, "CDT"},
               {~G[2027-11-07T05:00:00], ~G[2028-03-12T05:00:00], -18000, 0, "CST"},
               {~G[2028-03-12T05:00:00], ~G[2028-11-05T05:00:00], -18000, 3600, "CDT"}
             ]

      test_for_overlaps(map, "America/Havana")
    end

    # In 2026f Brazil ended DST on 1965-03-31 at 24:00 and on 1966-03-01 at 01:00.
    test "America/Sao_Paulo 1965-1967 transitions, including 24:00 rule times" do
      {:ok, map} =
        Tzdata.BasicDataMap.from_single_file_in_dir("test/tzdata_fixtures", "brazil_2026f")

      assert periods_between(
               map,
               "America/Sao_Paulo",
               ~G[1965-01-01T00:00:00],
               ~G[1967-06-01T00:00:00]
             ) == [
               {~G[1964-03-01T02:00:00], ~G[1965-01-31T03:00:00], -10800, 0, "-03"},
               {~G[1965-01-31T03:00:00], ~G[1965-04-01T02:00:00], -10800, 3600, "-02"},
               {~G[1965-04-01T02:00:00], ~G[1965-12-01T03:00:00], -10800, 0, "-03"},
               {~G[1965-12-01T03:00:00], ~G[1966-03-01T03:00:00], -10800, 3600, "-02"},
               {~G[1966-03-01T03:00:00], ~G[1966-11-01T03:00:00], -10800, 0, "-03"},
               {~G[1966-11-01T03:00:00], ~G[1967-03-01T02:00:00], -10800, 3600, "-02"},
               {~G[1967-03-01T02:00:00], ~G[1967-11-01T03:00:00], -10800, 0, "-03"}
             ]

      test_for_overlaps(map, "America/Sao_Paulo")
    end

    # In 2026e Ireland fell back on 1925-09-20, via a zone line UNTIL of
    # "1925 Sep Sun>=16 2:00s".
    test "Europe/Dublin falls back on 1925-09-20" do
      {:ok, map} =
        Tzdata.BasicDataMap.from_single_file_in_dir("test/tzdata_fixtures", "dublin_2026e")

      assert periods_between(
               map,
               "Europe/Dublin",
               ~G[1925-01-01T00:00:00],
               ~G[1926-12-31T00:00:00]
             ) == [
               {~G[1924-09-21T02:00:00], ~G[1925-04-19T02:00:00], 0, 0, "GMT"},
               {~G[1925-04-19T02:00:00], ~G[1925-09-20T02:00:00], 0, 3600, "IST"},
               {~G[1925-09-20T02:00:00], ~G[1926-04-18T02:00:00], 0, 0, "GMT"},
               {~G[1926-04-18T02:00:00], ~G[1926-10-03T02:00:00], 0, 3600, "IST"},
               {~G[1926-10-03T02:00:00], ~G[1927-04-10T02:00:00], 0, 0, "GMT"}
             ]

      test_for_overlaps(map, "Europe/Dublin")
    end
  end

  test "Dublin with negative DST is handled correctly", %{map: map} do
    periods = calc_periods(map, "Europe/Dublin")

    summer_time_period =
      periods
      |> Enum.filter(fn period ->
        period.from.utc != :min and period.from.utc > ~G[2018-03-01T00:00:00] and
          period.until.utc < ~G[2018-12-01T00:00:00]
      end)
      |> hd

    assert summer_time_period == %{
             from: %{
               standard: 63_689_162_400,
               utc: 63_689_158_800,
               wall: 63_689_162_400
             },
             std_off: 0,
             until: %{
               standard: 63_707_911_200,
               utc: 63_707_907_600,
               wall: 63_707_911_200
             },
             utc_off: 3600,
             zone_abbr: "IST"
           }
  end
end
