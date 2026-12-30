/* Two screens of one model with one serial number: whichever an app chose has to be the one it shares when it comes back with
 * that choice. This is the portal's own code (TRACKER, its displaystatetracker.c), given a made-up set of screens, and the way
 * its screencast.c finds a choice again. Built and run by 04-build-portal.sh. */
#include TRACKER

static Monitor *
find (DisplayStateTracker *tracker, const char *match_string)
{
  GList *l, *m;

  for (l = display_state_tracker_get_logical_monitors (tracker); l; l = l->next)
    for (m = logical_monitor_get_monitors (l->data); m; m = m->next)
      if (g_strcmp0 (monitor_get_match_string (m->data), match_string) == 0)
        return m->data;
  return NULL;
}

int
main (void)
{
  const char *connectors[] = { "eDP-1", "DP-3", "DP-5", "HDMI-1", "DP-4" };
  const char *names[] = { "'BOE','0x0998','0x0'", "'SAM','Odyssey G5','A1'", "'SAM','Odyssey G5','A2'",
                          "'GSM','LG FHD','0x01'", "'GSM','LG FHD','0x01'" };
  GString *monitors = g_string_new ("["), *logical = g_string_new ("[");
  g_autoptr(GError) error = NULL;
  DisplayStateTracker *tracker;
  GVariant *made, *placed;
  int i, wrong = 0;

  for (i = 0; i < 5; i++)
    {
      g_string_append_printf (monitors, "%s(('%s',%s),[('m',1920,1080,60.0,1.0,[1.0],{'is-current':<true>})],{'is-builtin':<%s>})",
                              i ? "," : "", connectors[i], names[i], i ? "false" : "true");
      g_string_append_printf (logical, "%s(%d,0,1.0,uint32 0,%s,[('%s',%s)],@a{sv} {})",
                              i ? "," : "", i * 1920, i ? "false" : "true", connectors[i], names[i]);
    }
  g_string_append (monitors, "]");
  g_string_append (logical, "]");
  made = g_variant_parse (G_VARIANT_TYPE ("a((ssss)a(siiddada{sv})a{sv})"), monitors->str, NULL, NULL, &error);
  g_assert_no_error (error);
  placed = g_variant_parse (G_VARIANT_TYPE ("a(iiduba(ssss)a{sv})"), logical->str, NULL, NULL, &error);
  g_assert_no_error (error);

  tracker = display_state_tracker_get ();
  generate_monitors (tracker, made);
  generate_logical_monitors (tracker, placed);
  for (i = 0; i < 5; i++)
    {
      Monitor *got = find (tracker, monitor_get_match_string (g_hash_table_lookup (tracker->monitors, connectors[i])));
      const char *shared = got ? monitor_get_connector (got) : "nothing";

      g_print ("chose %s, shares %s\n", connectors[i], shared);
      wrong += g_strcmp0 (shared, connectors[i]) != 0;
    }
  /* A screen with a name of its own keeps it: it is found again on another connector */
  wrong += find (tracker, "SAM:Odyssey G5:A1") == NULL;
  return wrong;
}
