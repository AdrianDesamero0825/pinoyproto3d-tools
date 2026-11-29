(() => {
  const toggleButton = document.getElementById("deadlineToggle");
  const panel = document.getElementById("deadlinePanel");
  const closeButton = document.getElementById("deadlineClose");
  const countBadge = document.getElementById("deadlineCount");
  const summary = document.getElementById("deadlineSummary");
  const monthLabel = document.getElementById("deadlineMonth");
  const daysContainer = document.getElementById("deadlineDays");
  const listTitle = document.getElementById("deadlineListTitle");
  const upcomingButton = document.getElementById("deadlineUpcoming");
  const itemsContainer = document.getElementById("deadlineItems");
  const message = document.getElementById("deadlineMessage");
  const today = new Date();
  let visibleMonth = new Date(today.getFullYear(), today.getMonth(), 1);
  let selectedDate = "";
  let deadlines = [];
  let currentUserId = null;
  let sessionKnown = false;
  let loading = false;
  let statusMessage = "Sign in to see deadlines from Customer Tracker.";
  let loadSequence = 0;
  let deadlineClient = null;

  const dateKey = (date) => [
    date.getFullYear(),
    String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0")
  ].join("-");

  function parseDate(value) {
    if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value.slice(0, 10))) return null;
    const [year, month, day] = value.slice(0, 10).split("-").map(Number);
    const date = new Date(year, month - 1, day);
    return date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day ? date : null;
  }

  function formatDate(date, options = { month: "short", day: "numeric", year: "numeric" }) {
    return new Intl.DateTimeFormat("en-PH", options).format(date);
  }

  function dayDifference(date) {
    const target = Date.UTC(date.getFullYear(), date.getMonth(), date.getDate());
    const currentDate = new Date();
    const current = Date.UTC(currentDate.getFullYear(), currentDate.getMonth(), currentDate.getDate());
    return Math.round((target - current) / 86400000);
  }

  function updateSummary() {
    if (!currentUserId) {
      summary.textContent = "Sign in to see your project deadlines.";
      countBadge.hidden = true;
      return;
    }
    if (loading) {
      summary.textContent = "Loading deadlines…";
      return;
    }
    const overdueCount = deadlines.filter((deadline) => dayDifference(deadline.date) < 0).length;
    summary.textContent = `${deadlines.length} ${deadlines.length === 1 ? "deadline" : "deadlines"}${overdueCount ? ` · ${overdueCount} overdue` : ""}`;
    countBadge.textContent = deadlines.length > 99 ? "99+" : String(deadlines.length);
    countBadge.hidden = deadlines.length === 0;
    countBadge.classList.toggle("has-overdue", overdueCount > 0);
    toggleButton.setAttribute("aria-label", `Open deadline calendar, ${deadlines.length} active deadlines${overdueCount ? `, ${overdueCount} overdue` : ""}`);
  }

  function renderCalendar() {
    monthLabel.textContent = formatDate(visibleMonth, { month: "long", year: "numeric" });
    daysContainer.replaceChildren();
    const firstDay = new Date(visibleMonth.getFullYear(), visibleMonth.getMonth(), 1);
    const gridStart = new Date(firstDay.getFullYear(), firstDay.getMonth(), 1 - firstDay.getDay());
    const deadlineCounts = new Map();
    deadlines.forEach((deadline) => {
      const key = dateKey(deadline.date);
      deadlineCounts.set(key, (deadlineCounts.get(key) || 0) + 1);
    });

    for (let index = 0; index < 42; index += 1) {
      const date = new Date(gridStart.getFullYear(), gridStart.getMonth(), gridStart.getDate() + index);
      const key = dateKey(date);
      const count = deadlineCounts.get(key) || 0;
      const dayButton = document.createElement("button");
      dayButton.type = "button";
      dayButton.className = "deadline-day";
      dayButton.textContent = String(date.getDate());
      dayButton.setAttribute("aria-label", `${formatDate(date)}, ${count ? `${count} ${count === 1 ? "deadline" : "deadlines"}` : "no deadlines"}`);
      dayButton.setAttribute("aria-pressed", String(key === selectedDate));
      if (date.getMonth() !== visibleMonth.getMonth()) dayButton.classList.add("is-outside");
      if (key === dateKey(new Date())) dayButton.classList.add("is-today");
      if (key === selectedDate) dayButton.classList.add("is-selected");
      if (count) dayButton.classList.add("has-deadline");
      dayButton.addEventListener("click", () => {
        selectedDate = key;
        visibleMonth = new Date(date.getFullYear(), date.getMonth(), 1);
        render();
      });
      daysContainer.append(dayButton);
    }
  }

  function renderItems() {
    const shownDeadlines = selectedDate
      ? deadlines.filter((deadline) => dateKey(deadline.date) === selectedDate)
      : deadlines;
    const visibleDeadlines = shownDeadlines.slice(0, 5);
    listTitle.textContent = selectedDate ? `Deadlines on ${formatDate(parseDate(selectedDate))}` : "Upcoming deadlines";
    upcomingButton.hidden = !selectedDate;
    itemsContainer.replaceChildren();

    visibleDeadlines.forEach((deadline) => {
      const item = document.createElement("li");
      const difference = dayDifference(deadline.date);
      item.className = `deadline-item${difference < 0 ? " is-overdue" : ""}`;
      const mark = document.createElement("span");
      mark.className = "deadline-item-mark";
      mark.setAttribute("aria-hidden", "true");
      const content = document.createElement("div");
      content.className = "deadline-item-content";
      const title = document.createElement("div");
      title.className = "deadline-item-title";
      title.textContent = deadline.project || "Untitled project";
      const meta = document.createElement("div");
      meta.className = "deadline-item-meta";
      const customer = document.createElement("span");
      customer.textContent = deadline.customer || "Customer not set";
      const when = document.createElement("span");
      when.className = "deadline-item-when";
      when.textContent = difference < 0
        ? `${Math.abs(difference)} ${Math.abs(difference) === 1 ? "day" : "days"} overdue`
        : difference === 0 ? "Due today" : difference === 1 ? "Due tomorrow" : `In ${difference} days`;
      meta.append(customer, when);
      content.append(title, meta);
      item.append(mark, content);
      itemsContainer.append(item);
    });

    if (loading) {
      message.textContent = "Loading project deadlines…";
      message.classList.remove("is-error");
    } else if (statusMessage) {
      message.textContent = statusMessage;
      message.classList.toggle("is-error", statusMessage.startsWith("Could not"));
    } else if (shownDeadlines.length === 0) {
      message.textContent = selectedDate ? "No project deadlines on this date." : "No project deadlines yet. Add a target date in Customer Tracker.";
      message.classList.remove("is-error");
    } else if (shownDeadlines.length > visibleDeadlines.length) {
      message.textContent = `${shownDeadlines.length - visibleDeadlines.length} more deadlines. Select a date to view that day.`;
      message.classList.remove("is-error");
    } else {
      message.textContent = "";
      message.classList.remove("is-error");
    }
  }

  function render() {
    updateSummary();
    renderCalendar();
    renderItems();
  }

  async function refreshDeadlines() {
    if (!currentUserId) return;
    const requestId = ++loadSequence;
    loading = true;
    statusMessage = "";
    updateSummary();
    renderItems();
    try {
      const { data, error } = await deadlineClient
        .from("customer_trackers")
        .select("id,customer_name,project_name,stage,target_date")
        .not("target_date", "is", null)
        .order("target_date", { ascending: true })
        .limit(500);
      if (requestId !== loadSequence || !currentUserId) return;
      if (error) throw new Error(error.message);
      if (!Array.isArray(data)) throw new Error("The tracker query returned an invalid response.");
      deadlines = data
        .filter((row) => String(row.stage || "").trim().toLowerCase() !== "completed")
        .map((row) => ({
          date: parseDate(row.target_date),
          customer: String(row.customer_name || "").trim(),
          project: String(row.project_name || "").trim()
        }))
        .filter((deadline) => deadline.date)
        .sort((left, right) => left.date - right.date);
      statusMessage = "";
    } catch (error) {
      if (requestId !== loadSequence || !currentUserId) return;
      deadlines = [];
      statusMessage = `Could not load deadlines: ${error.message}`;
    } finally {
      if (requestId === loadSequence && currentUserId) {
        loading = false;
        render();
      }
    }
  }

  function setSession(session) {
    const nextUserId = session?.user?.id || null;
    if (sessionKnown && nextUserId === currentUserId) return;
    sessionKnown = true;
    currentUserId = nextUserId;
    loadSequence += 1;
    deadlines = [];
    loading = false;
    selectedDate = "";
    statusMessage = nextUserId ? "" : "Sign in to see deadlines from Customer Tracker.";
    render();
    if (nextUserId) refreshDeadlines();
  }

  function setPanelOpen(isOpen) {
    panel.hidden = !isOpen;
    toggleButton.setAttribute("aria-expanded", String(isOpen));
    if (isOpen) refreshDeadlines();
  }

  toggleButton.addEventListener("click", () => setPanelOpen(panel.hidden));
  closeButton.addEventListener("click", () => setPanelOpen(false));
  document.getElementById("deadlinePrevious").addEventListener("click", () => {
    visibleMonth = new Date(visibleMonth.getFullYear(), visibleMonth.getMonth() - 1, 1);
    selectedDate = "";
    render();
  });
  document.getElementById("deadlineNext").addEventListener("click", () => {
    visibleMonth = new Date(visibleMonth.getFullYear(), visibleMonth.getMonth() + 1, 1);
    selectedDate = "";
    render();
  });
  upcomingButton.addEventListener("click", () => {
    selectedDate = "";
    render();
  });
  document.addEventListener("pointerdown", (event) => {
    if (!panel.hidden && !panel.contains(event.target) && !toggleButton.contains(event.target)) setPanelOpen(false);
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && !panel.hidden) {
      setPanelOpen(false);
      toggleButton.focus();
    }
  });

  window.initializeDeadlineCalendar = function initializeDeadlineCalendar(supabaseClient) {
    deadlineClient = supabaseClient;
    supabaseClient.auth.onAuthStateChange((_event, session) => setSession(session));
    supabaseClient.auth.getSession()
      .then(({ data, error }) => {
        if (error) throw new Error(error.message);
        setSession(data.session);
      })
      .catch((error) => {
        statusMessage = `Could not check sign-in status: ${error.message}`;
        render();
      });
    render();
  };
})();
