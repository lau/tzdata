defmodule Tzdata.TimeZoneDatabaseTest do
  use ExUnit.Case, async: true
  alias Tzdata.TimeZoneDatabase

  describe "time_zone_periods_from_wall_datetime" do
    test "gap at DST change" do
      cet = %{
        from_wall: ~N[2018-10-28 02:00:00],
        std_offset: 0,
        until_wall: ~N[2019-03-31 02:00:00],
        utc_offset: 3600,
        zone_abbr: "CET"
      }

      cest = %{
        from_wall: ~N[2019-03-31 03:00:00],
        std_offset: 3600,
        until_wall: ~N[2019-10-27 03:00:00],
        utc_offset: 3600,
        zone_abbr: "CEST"
      }

      assert {:gap, {^cet, ~N[2019-03-31 02:00:00]}, {^cest, ~N[2019-03-31 03:00:00]}} =
               TimeZoneDatabase.time_zone_periods_from_wall_datetime(
                 ~N[2019-03-31 02:30:00],
                 "Europe/Copenhagen"
               )

      # Near edge (See #110)
      assert {:gap, {^cet, ~N[2019-03-31 02:00:00]}, {^cest, ~N[2019-03-31 03:00:00]}} =
               TimeZoneDatabase.time_zone_periods_from_wall_datetime(
                 ~N[2019-03-31 02:00:00],
                 "Europe/Copenhagen"
               )

      # Far edge
      assert {:gap, {^cet, ~N[2019-03-31 02:00:00]}, {^cest, ~N[2019-03-31 03:00:00]}} =
               TimeZoneDatabase.time_zone_periods_from_wall_datetime(
                 ~N[2019-03-31 02:59:59],
                 "Europe/Copenhagen"
               )
    end

    test "gap at DST change in the far future" do
      # Later than the precompiled periods
      cet = %{
        from_wall: ~N[2099-10-25 02:00:00],
        std_offset: 0,
        until_wall: ~N[2100-03-28 02:00:00],
        utc_offset: 3600,
        zone_abbr: "CET"
      }

      cest = %{
        from_wall: ~N[2100-03-28 03:00:00],
        std_offset: 3600,
        until_wall: ~N[2100-10-31 03:00:00],
        utc_offset: 3600,
        zone_abbr: "CEST"
      }

      # Arctic/Longyearbyen is a link
      for time_zone <- ["Europe/Berlin", "Arctic/Longyearbyen"] do
        assert {:gap, {cet, ~N[2100-03-28 02:00:00]}, {cest, ~N[2100-03-28 03:00:00]}} ==
                 TimeZoneDatabase.time_zone_periods_from_wall_datetime(
                   ~N[2100-03-28 02:30:00],
                   time_zone
                 )
      end

      # In the southern hemisphere the gap is late in the year
      assert {:gap, before_gap, after_gap} =
               DateTime.from_naive(~N[2100-10-03 02:30:00], "Australia/Sydney", TimeZoneDatabase)

      assert DateTime.to_iso8601(before_gap) == "2100-10-03T01:59:59.999999+10:00"
      assert DateTime.to_iso8601(after_gap) == "2100-10-03T03:00:00+11:00"
    end
  end

  test "Zones that use %z for abbreveation" do
    assert {:ok,
            %{
              zone_abbr: "-12",
              utc_offset: -43200,
              std_offset: 0,
              from_wall: :min,
              until_wall: :max
            }} ==
             TimeZoneDatabase.time_zone_periods_from_wall_datetime(
               ~N[2019-03-31 02:59:59],
               "Etc/GMT+12"
             )

    assert {:ok,
            %{
              from_wall: ~N[1937-01-01 00:15:00],
              std_offset: 0,
              until_wall: ~N[1942-08-01 00:00:00],
              utc_offset: 9900,
              zone_abbr: "+0245"
            }} ==
             TimeZoneDatabase.time_zone_periods_from_wall_datetime(
               ~N[1940-01-01 10:59:59],
               "Africa/Nairobi"
             )

    assert {:ok,
            %{
              from_wall: ~N[1978-06-29 00:00:00],
              std_offset: 0,
              until_wall: ~N[1983-07-31 02:00:00],
              utc_offset: 10800,
              zone_abbr: "+03"
            }} ==
             TimeZoneDatabase.time_zone_periods_from_wall_datetime(
               ~N[1983-01-01 10:59:59],
               "Europe/Istanbul"
             )

    assert {:ok,
            %{
              from_wall: ~N[1983-07-31 03:00:00],
              std_offset: 3600,
              until_wall: ~N[1983-10-02 02:00:00],
              utc_offset: 10800,
              zone_abbr: "+04"
            }} ==
             TimeZoneDatabase.time_zone_periods_from_wall_datetime(
               ~N[1983-09-01 10:59:59],
               "Europe/Istanbul"
             )

    assert {:ok,
            %{
              from_wall: ~N[2015-10-04 01:30:00],
              std_offset: 0,
              until_wall: ~N[2019-10-06 02:00:00],
              utc_offset: 39600,
              zone_abbr: "+11"
            }} ==
             TimeZoneDatabase.time_zone_periods_from_wall_datetime(
               ~N[2019-01-01 10:59:59],
               "Pacific/Norfolk"
             )
  end
end
