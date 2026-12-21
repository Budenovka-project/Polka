import { useState } from 'react'
import { Check, ChevronRight, PackageSearch, Star } from 'lucide-react'
import {
  api,
  date,
  money,
  statuses,
  useLoad,
  useAction,
  TrackCode,
  Loading,
  Empty,
  Heading,
  ErrorBox,
  formData,
  go,
} from './shared'
import { addressText } from './Account'

function Timeline({ order }) {
  const steps =
    order.status === 'cancelled' ? order.history.map((h) => h.status) : Object.keys(statuses).slice(0, 5)
  return (
    <ol className="timeline">
      {steps.map((s) => {
        const h = order.history.find((h) => h.status === s)
        return (
          <li key={s} className={h ? 'done' : ''}>
            <span>{h && <Check size={15} />}</span>
            <div>
              {statuses[s]}
              {h && <small>{date(h.changed_at)}</small>}
            </div>
          </li>
        )
      })}
    </ol>
  )
}

export function Tracking({ number }) {
  const [value, setValue] = useState(number || '')
  const resource = useLoad(number ? '/track/' + encodeURIComponent(number) : null, { poll: 12000 })
  return (
    <div className="narrow">
      <Heading>Отследить заказ</Heading>
      <section className="panel stack">
        <form
          className="stack"
          onSubmit={(e) => {
            e.preventDefault()
            if (value.trim() === number) resource.refresh()
            else go('/track/' + encodeURIComponent(value.trim()))
          }}
        >
          <label>
            Трек-номер
            <input
              required
              placeholder="Введите номер из письма"
              value={value}
              onChange={(e) => setValue(e.target.value.trim())}
            />
          </label>
          <button className="primary">
            <PackageSearch size={20} /> Отследить
          </button>
        </form>
        {number &&
          (resource.data ? (
            <>
              <h2>{statuses[resource.data.status]}</h2>
              <Timeline order={resource.data} />
            </>
          ) : (
            <Loading resource={resource} />
          ))}
      </section>
    </div>
  )
}

export function OrderList({ mode = 'buyer' }) {
  const path = mode === 'buyer' ? '/orders' : '/' + mode + '/orders'
  const resource = useLoad(path, { many: true, poll: 15000 })
  if (!resource.data) return <Loading resource={resource} />
  return resource.data.length ? (
    <section className="panel">
      {resource.data.map((o) => (
        <a className="orderRow" href={'#/order/' + o.id + '/' + mode} key={o.id}>
          <div>
            <b>Заказ №{o.id}</b>
            <small>{date(o.created_at)}</small>
          </div>
          <span className={'status ' + o.status}>{statuses[o.status]}</span>
          <b>{money(o.total_amount)}</b>
          <ChevronRight size={20} />
        </a>
      ))}
    </section>
  ) : (
    <Empty title="Заказов пока нет" />
  )
}

function Review({ item }) {
  const { busy, run, error } = useAction()
  const [open, setOpen] = useState(false)
  const [saved, setSaved] = useState(false)
  const [score, setScore] = useState(5)
  function submit(e) {
    e.preventDefault()
    const data = formData(e)
    run(async () => {
      await api('/products/' + item.product_id + '/review', 'PUT', { score, comment: data.comment })
      setSaved(true)
      setOpen(false)
    })
  }
  return open ? (
    <form className="stack" onSubmit={submit}>
      <div className="stars">
        {[1, 2, 3, 4, 5].map((n) => (
          <button key={n} aria-label={'Оценка ' + n} type="button" onClick={() => setScore(n)}>
            <Star fill={n <= score ? 'currentColor' : 'none'} />
          </button>
        ))}
      </div>
      <textarea name="comment" maxLength={3000} placeholder="Комментарий о товаре" />
      <ErrorBox message={error} />
      <button disabled={busy} className="soft">
        Опубликовать отзыв
      </button>
    </form>
  ) : (
    <button className="textButton" onClick={() => setOpen(true)}>
      {saved ? 'Отзыв сохранён · Изменить' : 'Оставить отзыв'}
    </button>
  )
}

const nextStatus = {
  created: 'assembling',
  assembling: 'handed_over',
  handed_over: 'in_transit',
  in_transit: 'delivered',
}
const actions = {
  assembling: 'Начать сборку',
  handed_over: 'Передать в доставку',
  in_transit: 'Отметить в пути',
  delivered: 'Подтвердить вручение',
}
export function Order({ id, mode }) {
  const seller = mode === 'seller'
  const admin = mode === 'admin'
  const resource = useLoad('/orders/' + id, { poll: 10000 })
  const audit = useLoad(admin ? '/admin/orders/' + id + '/history' : null, { poll: 10000 })
  const { busy, run, error } = useAction()
  const [comment, setComment] = useState('')
  const [paid, setPaid] = useState(false)
  const o = resource.data
  if (!o) return <Loading resource={resource} />
  const early = ['created', 'assembling'].includes(o.status)
  const next = nextStatus[o.status]
  function update(status) {
    if (status === 'cancelled' && !window.confirm('Отменить заказ №' + id + '?')) return
    run(async () => {
      if (admin)
        await api('/admin/orders/' + id + '/status', 'PUT', {
          status,
          comment,
          payment_received: status === 'delivered' && paid,
        })
      else if (seller) await api('/seller/orders/' + id + '/status', 'PUT', { status })
      else await api('/orders/' + id + '/cancel', 'POST')
      setComment('')
      setPaid(false)
      resource.refresh()
      audit.refresh()
    })
  }
  return (
    <>
      <Heading back={seller ? '/seller/orders' : admin ? '/admin' : '/orders'}>Заказ №{id}</Heading>
      <div className="columns">
        <section className="panel stack">
          <div className="split">
            <h2>Состав заказа</h2>
            <b>{money(o.total_amount)}</b>
          </div>
          {o.items.map((i) => (
            <div className="orderItem" key={i.product_id}>
              <div className="split">
                <span>{i.title_at_purchase}</span>
                <b>
                  {i.quantity} × {money(i.unit_price)}
                </b>
              </div>
              {o.status === 'delivered' && !seller && !admin && <Review item={i} />}
            </div>
          ))}
          <h3>Адрес доставки</h3>
          <span>{addressText(o)}</span>
          <h3>Оплата</h3>
          <span>
            {{ pending: 'При получении', paid: 'Оплачено', cancelled: 'Отменена' }[o.payment_status]}
          </span>
          {admin && next && (
            <label>
              Комментарий администратора
              <input value={comment} onChange={(e) => setComment(e.target.value)} maxLength={150} />
            </label>
          )}
          {admin && next === 'delivered' && (
            <label className="check">
              <input type="checkbox" checked={paid} onChange={(e) => setPaid(e.target.checked)} /> Оплата
              получена
            </label>
          )}
          {next && (admin || (seller && early)) && (
            <button
              className="primary"
              onClick={() => update(next)}
              disabled={busy || (admin && (!comment.trim() || (next === 'delivered' && !paid)))}
            >
              {actions[next]}
            </button>
          )}
          {early && (
            <button
              className="ghost danger"
              disabled={busy || (admin && !comment.trim())}
              onClick={() => update('cancelled')}
            >
              Отменить заказ
            </button>
          )}
          <ErrorBox message={error} />
        </section>
        <aside className="panel stack">
          <h2>{statuses[o.status]}</h2>
          <div>
            <small>Трек-номер</small>
            <TrackCode value={o.tracking_number} />
          </div>
          <Timeline order={o} />
        </aside>
      </div>
      {admin && (
        <section className="panel stack">
          <h2>Журнал заказа</h2>
          {audit.data ? (
            audit.data.map((h) => (
              <div key={h.id}>
                {date(h.changed_at)} · {statuses[h.status]} · {h.actor}
                {h.comment && ' · ' + h.comment}
                <small>{h.sent_at ? 'Письмо отправлено' : h.last_error || 'Письмо не отправлено'}</small>
              </div>
            ))
          ) : (
            <Loading resource={audit} />
          )}
        </section>
      )}
    </>
  )
}
