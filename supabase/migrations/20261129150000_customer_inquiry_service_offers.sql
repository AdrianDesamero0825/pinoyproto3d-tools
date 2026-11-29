-- Keep historical inquiry service labels valid while accepting only the current offers on intake.
alter table public.customer_inquiries
  drop constraint if exists customer_inquiries_service_check;

alter table public.customer_inquiries
  add constraint customer_inquiries_service_check
  check (service in (
    '3D Modelling & Design',
    '3D Printing',
    'Prototype or custom part',
    'Not sure yet',
    '3D Modelling (CAD only)',
    '3D Print (3D print only)',
    '3D Modelling & Print (Both)'
  ));
